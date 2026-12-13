# frozen_string_literal: true

module CrossTenant
  # Liste d'urgence et évacuation d'un site (URG-01 à 04), seul chemin autorisé pour ces lectures inter-entités
  # (exception nommée du plan du lot 2, relecture humaine) :
  # - l'acteur doit détenir evacuation.manage (ou export.emergency pour la seule liste) dans l'entité courante, et
  #   l'entité courante doit desservir le site ; jamais un autre site ;
  # - PENDANT une évacuation du site, la liste couvre TOUTES les entités actives du site (Q-L2-2 : sécurité des
  #   personnes), quelle que soit l'entité qui l'a lancée, pour evacuation.manage seulement (un rôle d'export seul
  #   garde le périmètre de son entité) ; hors évacuation, ou une fois l'évacuation TERMINÉE, l'entité courante
  #   seulement ; la liste d'une évacuation terminée se limite aux personnes arrivées avant sa fin ;
  # - une seule évacuation ouverte par site, toutes entités confondues (verrou applicatif) ;
  # - toute lecture qui inclut une autre entité est journalisée (cross_tenant.read, scope « emergency »), sans nom.
  # - les employés présents (OPT-02, présence pointée du jour du site, non partis) figurent dans la liste et l'appel
  #   comme les visiteurs, avec la même règle de périmètre (kind « employee », sans hôte) ;
  # - les employés DÉCLARÉS actifs du site (V2-1, SiteStaff : source indépendante du pointage) y figurent aussi, toujours
  #   (kind « staff », sans heure d'arrivée ni hôte, service à la place de l'entreprise), même périmètre ;
  # Les lignes sont construites sous la portée levée ; rien n'est chargé paresseusement après.
  module Emergency
    # people : personnes que la ligne représente (audit neutre du 26/11 : un groupe de 6 enregistré par son responsable
    # comptait pour 1). Une visite de groupe vaut ses participants, répartis sur ses passages listés (un passage par
    # personne importée ne compte jamais deux fois) ; toute autre ligne vaut 1.
    # phone_masked / phone_source : numéro de la VISITE (saisi à la borne ou donné par le lien), masqué (décision 23h18).
    Row = Data.define(:tenant_name, :check_in_id, :visitor_name, :company, :host_name, :arrived_at, :left_at, :participants, :entrance,
                      :mark_point, :marked_at, :marked_by, :kind, :people, :phone_masked, :phone_source, :badge_number) do
      # Champs ajoutés par les lots B (téléphone) et C (numéro de badge) : nuls par défaut ; une
      # ligne construite sans eux (employé déclaré du lot A, sans passage ni badge ni téléphone) reste valable.
      def initialize(phone_masked: nil, phone_source: nil, badge_number: nil, **fields)
        super(phone_masked: phone_masked, phone_source: phone_source, badge_number: badge_number, **fields)
      end

      # Employé pointé (OPT-02) ou déclaré sur le site (V2-1) : jamais montré aux autres entités hors évacuation.
      def employee? = %w[employee staff].include?(kind)
    end
    Status = Data.define(:public_id, :drill, :started_at, :ended_at, :triggered_by, :tenant_name, :sms_sent_at, :sms_count, :sms)
    REPORT_DAYS = 7 # rapport post-évacuation (URG-06) lisible 7 jours après la fin, comme la dernière évacuation affichée

    module_function

    def allowed?(site, context, export: false)
      tenant = context.tenant
      return false if tenant.nil? || !site.served_by?(tenant)

      permissions = [ Seuil::Permissions::EVACUATION_MANAGE ]
      permissions += [ Seuil::Permissions::EXPORT_EMERGENCY, Seuil::Permissions::EXPORT_ALL ] if export
      context.any?(*permissions)
    end

    # Évacuation en cours sur le site, lancée par n'importe quelle entité du site.
    def ongoing(site)
      ActsAsTenant.without_tenant { Evacuation.where(site_id: site.id, ended_at: nil).order(:started_at).first }
    end

    # Heures de clôture des évacuations closes du site commencées depuis `since` (la personne était là) et terminées
    # après `after` (départ automatique du soir : AutoCheckout#departure_time).
    def ended_after(site, since:, after:)
      ActsAsTenant.without_tenant do
        Evacuation.where(site_id: site.id, started_at: since.., ended_at: after..).pluck(:ended_at)
      end
    end

    # Passage gardé sur la liste d'une évacuation : présent, parti après son début, ou départ ENREGISTRÉ après son début
    # (heure de départ déclarée antérieure : défense en profondeur, audit du 16/11).
    def listed_check_ins(scope, evacuation)
      return scope.where(left_at: nil) unless evacuation

      scope.where(left_at: nil).or(scope.where(left_at: evacuation.started_at..)).or(scope.where(left_recorded_at: evacuation.started_at..))
    end

    def status(evacuation)
      return nil if evacuation.nil?

      ActsAsTenant.without_tenant do
        Status.new(public_id: evacuation.public_id, drill: evacuation.drill, started_at: evacuation.started_at,
                   ended_at: evacuation.ended_at, triggered_by: evacuation.triggered_by&.name, tenant_name: evacuation.tenant.name,
                   sms_sent_at: evacuation.sms_sent_at, sms_count: evacuation.sms_count, sms: sms_progress(evacuation))
      end
    end

    # Évacuation désignée par son identifiant public, si elle concerne un site que l'acteur peut gérer ; nil sinon.
    # Une évacuation TERMINÉE n'est plus trouvée que par l'entité qui l'a lancée (G5 PC3) : le périmètre de tout le
    # site ne vaut que pendant l'évacuation.
    def find(public_id, context)
      evacuation = ActsAsTenant.without_tenant { Evacuation.includes(:site).find_by(public_id: public_id.to_s) }
      return nil if evacuation.nil? || !allowed?(evacuation.site, context)
      return nil if evacuation.ended_at && evacuation.tenant_id != context.tenant.id

      evacuation
    end

    # Lance une évacuation (URG-02) ; rend [évacuation, créée?] : si une évacuation est déjà ouverte sur le site, la
    # rend sans en créer une autre (deux déclenchements simultanés → une seule).
    def start!(site, context, drill:)
      with_site_lock(site) do
        existing = ongoing(site)
        next [ existing, false ] if existing

        evacuation = ActsAsTenant.with_tenant(context.tenant) do
          Evacuation.create!(site: site, started_at: Time.current, drill: drill, triggered_by: context.user)
        end
        ActsAsTenant.without_tenant { snapshot_staff!(evacuation) } # liste figée des employés déclarés (URG-06)
        [ evacuation, true ]
      rescue ActiveRecord::RecordNotUnique
        # Déclenchement simultané sur une autre connexion : l'index unique de la base a tranché.
        [ ongoing(site), false ]
      end
    end

    # Termine l'évacuation (URG-02), quelle que soit l'entité du site qui l'a lancée ; rapport en compteurs.
    def end!(evacuation, context)
      with_site_lock(evacuation.site) do
        next evacuation unless evacuation.ended_at.nil?

        ActsAsTenant.without_tenant { snapshot_staff!(evacuation) } # déclarés pendant l'évacuation : figés aussi
        rows = roster(evacuation.site, context, evacuation: evacuation, journal: false)
        ended_at = Time.current
        # Rapport post-évacuation (URG-06) : compteurs seulement (aucun nom dans la base) ; durée, non pointés (ni en
        # sécurité ni sortis), répartition par point de rassemblement.
        report = { "people" => people(rows), "safe" => people(rows.select(&:marked_at)), "left" => people(rows.select(&:left_at)),
                   "missing" => people(rows.select { |row| row.marked_at.nil? && row.left_at.nil? }),
                   "duration_s" => (ended_at - evacuation.started_at).to_i,
                   "points" => rows.select(&:marked_at).group_by(&:mark_point).transform_values { |marked| people(marked) },
                   "ended_by_tenant" => context.tenant.public_id }
        ActsAsTenant.without_tenant { evacuation.update!(ended_at: ended_at, report: report) }
        evacuation
      end
    end

    # Dernière évacuation terminée du site (7 jours), quelle que soit l'entité qui l'a lancée (URG-06) ; l'appelant
    # vérifie evacuation.manage, le rapport ne nomme que les personnes de l'entité qui le lit.
    def last_ended(site)
      ActsAsTenant.without_tenant { Evacuation.where(site_id: site.id).where(ended_at: REPORT_DAYS.days.ago..).order(ended_at: :desc).first }
    end

    # Évacuation terminée d'un site que l'entité dessert, pour son rapport (URG-06) : à toute entité du site qui détient
    # evacuation.manage ; le rapport ne nomme que ses propres personnes (les autres : compteurs du site seulement).
    # Même fenêtre de 7 jours que last_ended (revue sécurité 691d090, LOW) : passé ce délai, plus de lecture du site.
    def find_ended(public_id, context)
      evacuation = ActsAsTenant.without_tenant { Evacuation.includes(:site).find_by(public_id: public_id.to_s) }
      return nil if evacuation.nil? || evacuation.ended_at.nil? || evacuation.ended_at < REPORT_DAYS.days.ago || !allowed?(evacuation.site, context)

      evacuation
    end

    # Personnes de l'entité non pointées à la fin (ni en sécurité ni sorties), reconstituées depuis les passages et les
    # marquages de cette évacuation.
    # État à la fin de l'évacuation (G5 18h42) : une sortie badgée après ended_at ne retire pas le non-pointé du PDF,
    # comme elle ne le retire pas du compteur figé.
    def missing_rows(evacuation, context)
      ActsAsTenant.without_tenant { build_rows(evacuation.site, [ context.tenant.id ], evacuation) }
                  .select { |row| row.marked_at.nil? && (row.left_at.nil? || row.left_at > evacuation.ended_at) }
    end

    # Liste d'urgence (URG-01) : personnes sur site, et pendant une évacuation, aussi celles parties depuis son début
    # (comptées comme sorties) ; marquages de l'appel nominal.
    # Hors évacuation (ou sans evacuation.manage), l'accueil commun dont les entités partagent toutes deux leur registre
    # voit les présents du hall entier, comme au registre et à « Sur site » (REC-01, Q-L2-1 ; audit neutre du 26/11 :
    # 2 et 3 pour 5 personnes dans le même hall).
    # Hors évacuation : les VISITEURS des autres entités seulement (pas leurs employés, OPT-02), sans identifiant de
    # passage, et pour qui voit les présents de tout le hall (presence.read_all) — revue sécurité du 27/11, MEDIUM 1.
    def roster(site, context, evacuation: ongoing(site), journal: true)
      whole = whole_site?(site, context, evacuation)
      ids = if whole then site_tenant_ids(site)
      elsif context.can?(Seuil::Permissions::PRESENCE_READ_ALL) then CrossTenant::SiteRegistry.shared_ids(site, context)
      else [ context.tenant.id ]
      end
      if journal && ids.size > 1 # une ligne par session, périmètre et évacuation pendant 15 min (CrossTenant::ReadJournal)
        CrossTenant::ReadJournal.record(subject: site, tenants: ids, scope: "emergency", detail: { "evacuation" => (evacuation.public_id if whole) },
                                        tenant: context.tenant, actor: context.user)
      end
      ActsAsTenant.without_tenant do
        next build_rows(site, ids, evacuation) if whole || ids.size == 1

        others = build_rows(site, ids - [ context.tenant.id ], evacuation).reject(&:employee?).map { |row| row.with(check_in_id: nil) }
        in_arrival_order(build_rows(site, [ context.tenant.id ], evacuation) + others)
      end
    end

    # Périmètre de tout le site : évacuation OUVERTE et droit evacuation.manage (G5 PC3).
    def whole_site?(site, context, evacuation)
      evacuation.present? && evacuation.ended_at.nil? && allowed?(site, context)
    end

    # Nombre de personnes représentées par des lignes (groupes compris).
    def people(rows) = rows.sum(&:people)

    def site_tenant_ids(site)
      site.site_tenants.includes(:tenant).select { |st| st.tenant.active }.map(&:tenant_id)
    end

    def build_rows(site, ids, evacuation)
      scope = listed_check_ins(CheckIn.where(site_id: site.id, tenant_id: ids), evacuation)
      scope = scope.where(arrived_at: ...evacuation.ended_at) if evacuation&.ended_at
      check_ins, siblings = one_per_person(scope.includes(:visitor, :tenant, visit: :host_user).order(:arrived_at, :id).to_a)
      marks = evacuation ? RollCallMark.where(evacuation_id: evacuation.id).includes(:marked_by).index_by(&:check_in_id) : {}
      people = group_people(check_ins)
      participations = VisitVisitor.where(visit_id: check_ins.map(&:visit_id)).includes(:tenant).index_by { |vv| [ vv.visit_id, vv.visitor_id ] }
      visitors = check_ins.map do |check_in|
        phone = SmsConsent.visit_phone(participations[[ check_in.visit_id, check_in.visitor_id ]])
        mark = marks[check_in.id] || siblings.fetch(check_in.id, []).filter_map { |id| marks[id] }.first # marquage d'un doublon
        Row.new(tenant_name: check_in.tenant.name, check_in_id: check_in.public_id, visitor_name: check_in.visitor.full_name,
                company: check_in.shown_company, host_name: check_in.visit.host_user.name, arrived_at: check_in.arrived_at,
                left_at: check_in.left_at, participants: check_in.visit.participants_count, entrance: site.known_entrance_key(check_in.entrance_key), mark_point: mark&.assembly_point,
                marked_at: mark&.marked_safe_at, marked_by: mark&.marked_by&.name, kind: "visitor", people: people.fetch(check_in.id, 1),
                phone_masked: phone&.dig(:masked), phone_source: phone&.dig(:source),
                badge_number: check_in.badge_number.presence) # V2-13 : badge numéroté remis par l'accueil
      end
      presences = employee_presences(site, ids, evacuation)
      employees = employee_rows(presences, evacuation) + staff_rows(site, ids, evacuation, present: presences.map { |p| [ p.tenant_id, p.user_id ] })
      return visitors if employees.empty?

      in_arrival_order(visitors + employees)
    end

    # Ordre d'arrivée, stable pour une même heure (visiteurs d'abord, dans leur ordre) ; les employés déclarés, sans heure
    # d'arrivée, à la fin dans l'ordre de leur nom.
    def in_arrival_order(rows)
      rows.each_with_index.sort_by { |row, index| row.arrived_at ? [ 0, row.arrived_at.to_r, index ] : [ 1, row.visitor_name.to_s.downcase, index ] }.map(&:first)
    end

    # Employés déclarés du site (V2-1), sans pointage : hors évacuation, les déclarés actifs ; pendant une évacuation, sa
    # photo (EvacuationStaff, prise au début) plus les déclarés depuis ; une évacuation terminée, sa photo seule (URG-06 :
    # figée, même si la personne est ensuite désactivée ou retirée). Un employé déclaré dont le compte est déjà sur la
    # liste par son pointage (`present` : [entité, compte]) n'y est jamais compté deux fois. Marques de cette évacuation.
    def staff_rows(site, ids, evacuation, present: [])
      people = staff_people(site, ids, evacuation).reject { |person| person.user_id && present.include?([ person.tenant_id, person.user_id ]) }
      marks = evacuation ? RollCallMark.where(evacuation_id: evacuation.id).where.not(site_staff_id: nil).includes(:marked_by).index_by(&:site_staff_id) : {}
      people.sort_by { |person| [ person.name.to_s.downcase, person.site_staff_id ] }.map do |person|
        mark = marks[person.site_staff_id]
        Row.new(tenant_name: person.tenant_name, check_in_id: person.public_id, visitor_name: person.name, company: person.department,
                host_name: nil, arrived_at: nil, left_at: nil, participants: 1, entrance: nil, mark_point: mark&.assembly_point,
                marked_at: mark&.marked_safe_at, marked_by: mark&.marked_by&.name, kind: "staff", people: 1)
      end
    end

    StaffPerson = Data.define(:site_staff_id, :public_id, :tenant_id, :tenant_name, :user_id, :name, :department)

    def staff_people(site, ids, evacuation)
      live = SiteStaff.active.where(site_id: site.id, tenant_id: ids).includes(:tenant).map do |staff|
        StaffPerson.new(site_staff_id: staff.id, public_id: staff.public_id, tenant_id: staff.tenant_id, tenant_name: staff.tenant.name,
                        user_id: staff.user_id, name: staff.name, department: staff.department)
      end
      return live if evacuation.nil?

      frozen = EvacuationStaff.where(evacuation_id: evacuation.id, tenant_id: ids).includes(:tenant, :site_staff).map do |entry|
        StaffPerson.new(site_staff_id: entry.site_staff_id, public_id: entry.site_staff.public_id, tenant_id: entry.tenant_id,
                        tenant_name: entry.tenant.name, user_id: entry.site_staff.user_id, name: entry.name, department: entry.department)
      end
      return frozen if evacuation.ended_at

      known = frozen.map(&:site_staff_id)
      frozen + live.reject { |person| known.include?(person.site_staff_id) }
    end

    # Photo des employés déclarés actifs du site pour cette évacuation (toutes les entités du site) : au début, puis à la
    # fin pour ceux déclarés pendant ; jamais réécrite. Appelé sous la portée levée, dans le verrou du site.
    def snapshot_staff!(evacuation)
      known = EvacuationStaff.where(evacuation_id: evacuation.id).pluck(:site_staff_id)
      SiteStaff.active.where(site_id: evacuation.site_id, tenant_id: site_tenant_ids(evacuation.site)).where.not(id: known).find_each do |staff|
        EvacuationStaff.create!(tenant_id: staff.tenant_id, evacuation: evacuation, site_staff: staff, name: staff.name, department: staff.department)
      end
    end

    # Une ligne par PERSONNE (URG-01, REC-05 ; 28/11 20h35, défense en profondeur) : l'index unique interdit désormais
    # deux passages ouverts d'une même fiche sur un site, mais des données d'avant (ou une copie restaurée) peuvent en
    # avoir. Par personne (identity_key) et par entité, un seul passage listé : un passage encore ouvert d'abord (le plus ancien), sinon
    # le plus récent ; jamais une personne comptée deux fois à l'appel nominal ni sur le PDF.
    # Même personne : même fiche, ou deux fiches créées en double pour la même
    # IDENTITÉ dans l'entité, c'est-à-dire même nom normalisé ET même e-mail. Sans e-mail, deux fiches restent deux
    # personnes : deux homonymes ne sont jamais fusionnés sur la liste d'urgence (personne n'en disparaît).
    def identity_key(check_in)
      email = check_in.visitor.email.to_s.strip.downcase
      return [ check_in.tenant_id, :visitor, check_in.visitor_id ] if email.blank? || check_in.visitor.name_normalized.blank?

      [ check_in.tenant_id, check_in.visitor.name_normalized, email ]
    end

    # Rend [passages gardés, { passage gardé => identifiants des passages écartés }] (le marquage de l'appel fait sur un
    # passage écarté reste celui de la personne).
    def one_per_person(check_ins)
      siblings = {}
      kept = check_ins.group_by { |check_in| identity_key(check_in) }.values.map do |passages|
        chosen = passages.find { |check_in| check_in.left_at.nil? } || passages.max_by { |check_in| [ check_in.left_at, check_in.id ] }
        siblings[chosen.id] = passages.map(&:id) - [ chosen.id ] if passages.size > 1
        chosen
      end
      [ kept.sort_by { |check_in| [ check_in.arrived_at, check_in.id ] }, siblings ]
    end

    # Personnes par passage listé : une visite de N participants listée par k passages vaut N (au moins k) ; le premier
    # passage porte le reste du groupe, les autres valent 1.
    def group_people(check_ins)
      check_ins.group_by(&:visit_id).each_with_object({}) do |(_, passages), people|
        total = [ passages.first.visit.participants_count.to_i, passages.size ].max
        passages.each_with_index { |check_in, index| people[check_in.id] = index.zero? ? total - passages.size + 1 : 1 }
      end
    end

    # Employés présents (OPT-02) : présences arrivées dans les 24 heures qui précèdent l'évacuation (ou maintenant),
    # minuit ne fait sortir personne (G5 du 13/11 21h54 : employé de nuit) ; non parties, ou parties depuis le début de
    # l'évacuation ; même périmètre d'entités que les visiteurs. Dans le doute, sur la liste.
    def employee_presences(site, ids, evacuation)
      since = (evacuation&.started_at || Time.current) - EmployeePresence::OPEN_WINDOW
      scope = EmployeePresence.where(site_id: site.id, tenant_id: ids, arrived_at: since..)
      scope = evacuation ? scope.where(left_at: nil).or(scope.where(left_at: evacuation.started_at..)) : scope.where(left_at: nil)
      scope = scope.where(arrived_at: ...evacuation.ended_at) if evacuation&.ended_at
      scope.includes(:user, :tenant).order(:arrived_at, :id).to_a
    end

    def employee_rows(presences, evacuation)
      marks = evacuation ? RollCallMark.where(evacuation_id: evacuation.id).where.not(employee_presence_id: nil).includes(:marked_by).index_by(&:employee_presence_id) : {}
      presences.map do |presence|
        mark = marks[presence.id]
        Row.new(tenant_name: presence.tenant.name, check_in_id: presence.public_id, visitor_name: presence.user.name,
                company: nil, host_name: nil, arrived_at: presence.arrived_at, left_at: presence.left_at,
                participants: 1, entrance: nil, mark_point: mark&.assembly_point, marked_at: mark&.marked_safe_at, marked_by: mark&.marked_by&.name,
                kind: "employee", people: 1, phone_masked: nil, phone_source: nil, badge_number: nil)
      end
    end

    # Purge des présences d'employés (OPT-02, RetentionPurge, sous la portée de leur entité) : les marques d'appel qui
    # les désignent peuvent appartenir à l'évacuation d'une AUTRE entité du site ; elles sont effacées ici, par
    # identifiant de présence seulement.
    def forget_employee_presences!(presence_ids)
      ActsAsTenant.without_tenant { RollCallMark.where(employee_presence_id: presence_ids).delete_all }
    end

    # SMS d'évacuation aux visiteurs présents (URG-07 ; revue du 13/11) : pendant une évacuation OUVERTE, par
    # evacuation.manage d'une entité du site ; jamais pendant un exercice sauf choix explicite (drill_confirmed), et alors
    # pour les seuls visiteurs qui ont choisi le SMS (NOT-07). Sous le verrou du site, RIEN n'est envoyé : la liste des
    # destinataires est figée (EvacuationSms, une ligne par passage encore sur le site, toutes entités, Q-L2-2, numéro
    # valide d'un indicatif permis par l'entité du visiteur) puis EvacuationSmsJob envoie hors verrou : l'appel nominal
    # (mark!) et la fin d'évacuation ne l'attendent jamais. Pas de plafond ordinaire : la réserve de l'évacuation est sa
    # liste (au plus un SMS par passage). Renvoi : seuls les passages sans SMS parti (nouveaux présents, échecs) ;
    # sms_sent_at n'est posé par le job que quand toute la liste est partie. Rend { queued:, without_phone:, tenants:,
    # evacuation: } ou nil si un envoi est déjà en cours ou si tout est déjà parti.
    SmsRefused = Class.new(StandardError)
    # Une ligne « pending » ou « sending » plus vieille que cela n'a plus de job vivant.
    STALE_AFTER = 2.minutes
    # Indisponibilités d'affilée d'une passerelle avant de couper (G5 du 13/11, 22h26).
    CIRCUIT_TRIP = 3
    # Raisons d'un envoi sans aucun destinataire (contrôle d'Axionyx du 28/11, lot C, c2) : journalisées et dites à l'écran.
    SMS_NONE_REASONS = %w[nobody_present no_consent no_phone no_consent_or_phone gateway_unavailable].freeze

    def send_sms!(evacuation, context, drill_confirmed: false)
      raise SmsRefused, "forbidden" unless allowed?(evacuation.site, context)
      raise SmsRefused, "drill" if evacuation.drill && !drill_confirmed
      # Passerelle non reliée, mal configurée ou simulée en production : refus d'emblée, rien n'est figé (G5 Axionyx du
      # 14/11 09h26, LOW bloquant de la revue 11f025d) ; l'écran ne propose pas l'envoi.
      # Accueil commun (revue 09f29c2, LOW) : la passerelle qui compte est celle de l'entité de CHAQUE visiteur ; refus
      # seulement si aucune entité du site n'en a une reliée.
      linked = sms_tenant_ids(evacuation.site)
      fallback = platform_sms_fallback?
      raise SmsRefused, "unavailable" if linked.empty? && !fallback

      result = with_site_lock(evacuation.site) do
        ActsAsTenant.without_tenant { freeze_sms_list!(Evacuation.find(evacuation.id), linked, fallback) }
      end
      EvacuationSmsJob.perform_later(result[:evacuation].id) if result && result[:queued].positive?
      result
    end

    # Pourquoi personne n'est destinataire d'un envoi (queued = 0) : aucun présent, aucun accord SMS (exercice), aucun
    # numéro utilisable, ou les deux.
    def sms_none_reason(result)
      consent, phone = result[:without_consent].to_i.positive?, result[:without_phone].to_i.positive?
      return "no_consent_or_phone" if consent && phone
      return "no_consent" if consent
      return "no_phone" if phone

      "nobody_present"
    end

    # Entités du site dont la passerelle SMS est reliée (jamais une simulation en production) : l'écran propose l'envoi
    # dès qu'une d'elles en a une, et seules leurs listes sont figées (revue 09f29c2, LOW).
    # `screen: true` (écran d'urgence) : réglage seul, aucun adaptateur construit (DISP-02) ; l'envoi juge l'adaptateur.
    def sms_tenant_ids(site, screen: false)
      ActsAsTenant.without_tenant do
        Tenant.where(id: site_tenant_ids(site)).select do |tenant|
          screen ? Seuil::Adapters.configured?(:sms, tenant: tenant) : Seuil::Adapters.deliverable?(:sms, tenant: tenant)
        end.map(&:id)
      end
    end

    # Repli d'évacuation par la passerelle de la PLATEFORME : disponible quand l'installation
    # a sa propre passerelle réelle (gateway, jamais une simulation en production). L'alerte d'évacuation d'un visiteur
    # dont l'entité n'a pas de passerelle reliée part alors par elle (intérêt vital) ; aucun autre SMS ne l'emprunte.
    # `screen: true` : réglage seul, aucun adaptateur construit (DISP-02).
    def platform_sms_fallback?(screen: false)
      return false unless Seuil::Adapters.name_for(:sms) == "gateway"

      screen ? Seuil::Adapters.configured?(:sms) : Seuil::Adapters.deliverable?(:sms)
    end

    def freeze_sms_list!(evacuation, linked = sms_tenant_ids(evacuation.site), fallback = platform_sms_fallback?)
      raise SmsRefused, "ended" unless evacuation.ended_at.nil?
      # Envoi figé (job tué, redémarrage, file perdue) : AUCUNE ligne de cette évacuation n'a bougé depuis STALE_AFTER
      # (G5 du 13/11, 23h48 : une longue liste encore en cours avance, ses dernières lignes « pending » peuvent être vieilles
      # sans être perdues). Alors seulement, les lignes en attente ou en cours passent en échec, donc renvoyables ; la
      # réclamation atomique (pending → sending) empêche tout double envoi si l'ancien job repartait.
      rows = EvacuationSms.where(evacuation_id: evacuation.id)
      if rows.where(status: %w[pending sending]).exists?
        return nil if rows.maximum(:updated_at) >= STALE_AFTER.ago # envoi en cours

        rows.where(status: %w[pending sending]).update_all(status: "failed", updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      end

      check_ins = CheckIn.where(site_id: evacuation.site_id, tenant_id: site_tenant_ids(evacuation.site), left_at: nil)
                         .includes(:visitor, :tenant).to_a
      # Tour du CDC du 28/11 (lot B, B2) : les présents écartés faute d'accord SMS (exercice) sont COMPTÉS, comme les « sans
      # numéro » et les déjà prévenus : le compte rendu couvre chaque présent (sans nom).
      # Accord lu à l'envoi (décision 21h33) : celui de la visite OU l'accord durable du contact ; jamais la seule case Wi-Fi.
      check_ins, without_consent = check_ins.partition { |c| VisitVisitor.exists?(visit_id: c.visit_id, visitor_id: c.visitor_id, sms_opt_in: true) || c.visitor.sms_consent_at.present? } if evacuation.drill
      # (Entité reliée OU repli de la plateforme) ET numéro joignable (accord SMS de la visite, sinon profil : NOT-07) ;
      # sinon compté avec les « sans numéro », jamais figé (revues 09f29c2, a689103 ; G5 Axionyx 12h21).
      reachable, without = check_ins.partition do |c|
        (linked.include?(c.tenant_id) || fallback) && Seuil::Adapters::Sms::PhoneNumber.sendable(sms_number(c), c.tenant)
      end
      done = EvacuationSms.where(evacuation_id: evacuation.id, status: "sent").pluck(:check_in_id)
      reachable = reachable.uniq { |c| [ c.tenant_id, c.visitor_id ] }
      targets = reachable.reject { |c| done.include?(c.id) }
      return nil if targets.empty? && done.any?

      targets.each do |check_in|
        row = EvacuationSms.find_or_initialize_by(evacuation_id: evacuation.id, check_in_id: check_in.id)
        row.tenant_id = check_in.tenant_id if row.new_record? # entité du visiteur, figée (attr_readonly)
        row.update!(status: "pending", notification: nil)
      end
      evacuation.update!(sms_sent_at: nil) if targets.any?
      { queued: targets.size, without_phone: without.uniq { |c| [ c.tenant_id, c.visitor_id ] }.size,
        without_consent: Array(without_consent).uniq { |c| [ c.tenant_id, c.visitor_id ] }.size, already_sent: reachable.size - targets.size,
        tenants: (check_ins + Array(without_consent)).map(&:tenant_id).uniq, evacuation: evacuation }
    end

    # Envoi de la liste figée (EvacuationSmsJob, hors verrou) : chaque ligne réclamée (pending → sending) sous la
    # portée de l'entité du visiteur, remise immédiatement (SmsDeliveryJob exécuté ici) ; « sent » si la passerelle l'a
    # accepté, sinon « failed » (renvoi possible). Quand toute la liste est partie : sms_sent_at et sms_count.
    def deliver_sms!(evacuation_id)
      evacuation = ActsAsTenant.without_tenant { Evacuation.includes(:site).find(evacuation_id) }
      rows = ActsAsTenant.without_tenant { EvacuationSms.where(evacuation_id: evacuation.id, status: "pending").includes(check_in: %i[visitor tenant visit]).to_a }
      # Coupe-circuit par entité (passerelle de l'entité du visiteur) : après CIRCUIT_TRIP indisponibilités d'affilée, les
      # SMS restants de cette entité passent tout de suite en échec (renvoyables, l'écran le dit), au lieu d'attendre le
      # délai pour chaque présent.
      unavailable = Hash.new(0)
      rows.each do |row|
        tenant_id = row.tenant_id
        if unavailable[tenant_id] >= CIRCUIT_TRIP
          ActsAsTenant.without_tenant { EvacuationSms.where(id: row.id, status: "pending").update_all(status: "failed", updated_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
          next
        end
        unavailable[tenant_id] = deliver_one!(row, evacuation) == :unavailable ? unavailable[tenant_id] + 1 : 0
      end
      if unavailable.values.any? { |count| count >= CIRCUIT_TRIP }
        Rails.logger.warn({ event: "evacuation.sms_circuit_open", evacuation: evacuation.public_id }.to_json)
      end
      ActsAsTenant.without_tenant do
        statuses = EvacuationSms.where(evacuation_id: evacuation.id).group(:status).count
        evacuation.update!(sms_sent_at: Time.current, sms_count: statuses["sent"].to_i) if statuses.keys == [ "sent" ]
        evacuation.update!(sms_count: statuses["sent"].to_i) unless statuses.keys == [ "sent" ]
        record_delivery!(evacuation, statuses) if rows.any?
        statuses
      end
    end

    # Résultat RÉEL de la remise, journalisé par l'entité qui a lancé l'évacuation (contrôle d'Axionyx du 28/11, lot C,
    # c2 : « SMS d'évacuation envoyé » était écrit à la demande, même pour 0 SMS) : evacuation.sms_delivered (« envoyés »)
    # seulement si au moins un est parti, sinon evacuation.sms_failed (« non remis ») ; compteurs seulement (dont simulés :
    # démonstration), jamais un numéro ni un nom.
    def record_delivery!(evacuation, statuses)
      sent = statuses["sent"].to_i
      simulated = Notification.where(id: EvacuationSms.where(evacuation_id: evacuation.id, status: "sent").select(:notification_id), simulated: true).count
      after = { "evacuation" => evacuation.public_id, "drill" => evacuation.drill, "sent" => sent, "failed" => statuses["failed"].to_i }
      after["sent_simulated"] = simulated if simulated.positive?
      Seuil::Audit.record(sent.positive? ? "evacuation.sms_delivered" : "evacuation.sms_failed", actor: "sms", subject: evacuation.site,
                                                                                                 tenant: evacuation.tenant, after: after)
    end

    # Numéro de l'accord SMS de la visite (NOT-07, donné par le lien), sinon celui du profil.
    def sms_number(check_in)
      VisitVisitor.find_by(visit_id: check_in.visit_id, visitor_id: check_in.visitor_id)&.sms_phone.presence || check_in.visitor.phone
    end

    def deliver_one!(row, evacuation)
      claimed = ActsAsTenant.without_tenant { EvacuationSms.where(id: row.id, status: "pending").update_all(status: "sending", updated_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
      return unless claimed == 1

      check_in = row.check_in
      status = ActsAsTenant.with_tenant(check_in.tenant) do
        notification = Notifier.sms(template: "sms.evacuation", to: sms_number(check_in), locale: sms_locale(check_in),
                                    visit: check_in.visit, params: { site: evacuation.site, drill: evacuation.drill }, deliver_now: true)
        row.update!(notification: notification)
        # Passerelle indisponible : pas de reprise différée pour ce SMS (elle doublerait un renvoi) ; la ligne passe en
        # échec et se renvoie depuis l'écran.
        unavailable = notification.reload.status == "queued" # passerelle indisponible (reprise programmée par la remise)
        notification.update!(status: "failed", error: "unavailable") if unavailable
        unavailable ? :unavailable : (%w[sent delivered].include?(notification.status) ? "sent" : "failed")
      end
      ActsAsTenant.without_tenant { row.update!(status: status == :unavailable ? "failed" : status) }
      status.to_sym
    rescue StandardError => e
      Rails.logger.error({ event: "evacuation.sms_failed", error: e.class.name }.to_json)
      ActsAsTenant.without_tenant { EvacuationSms.where(id: row.id).update_all(status: "failed", updated_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
    end

    # Langue du visiteur (revue du 13/11, LOW) : celle de son invitation pour cette visite, sinon celle de son entité.
    # Appelé sous la portée de l'entité du visiteur.
    def sms_locale(check_in)
      participation = VisitVisitor.find_by(visit_id: check_in.visit_id, visitor_id: check_in.visitor_id)
      participation ? VisitReminder.locale_for(participation, check_in.tenant) : check_in.tenant.default_locale
    end

    # État de l'envoi pour l'écran : compteurs par statut (toutes entités : ce ne sont que des nombres).
    def sms_progress(evacuation)
      ActsAsTenant.without_tenant { EvacuationSms.where(evacuation_id: evacuation.id).group(:status).count }
    end

    # Appel nominal (URG-03) : marque « en sécurité » à un point de rassemblement une personne de la liste de CETTE
    # évacuation (toutes entités du site) ; idempotent (index unique évacuation × passage : un double marquage
    # simultané ne crée qu'une ligne). Rend [marque, créée?] ; nil si le passage n'est pas dans la liste.
    def mark!(evacuation, check_in_public_id, point:, context:)
      with_site_lock(evacuation.site) { ActsAsTenant.without_tenant { mark_unlocked!(evacuation, check_in_public_id, point, context) } }
    end

    # Sous le verrou du site, comme end! : aucune marque ne s'écrit après la fin (G5 PC3) ; :ended si terminée.
    def mark_unlocked!(evacuation, check_in_public_id, point, context)
      return :ended if Evacuation.where(id: evacuation.id).where.not(ended_at: nil).exists?

      subject = listed_subject(evacuation, check_in_public_id)
      return nil if subject.nil?

      key = subject_key(subject)
      existing = RollCallMark.find_by(evacuation_id: evacuation.id, key => subject.id)
      return [ existing, false ] if existing

      # Sujet passé en objet : l'association reste chargée (une relecture sous la portée d'une autre entité la perdrait).
      mark = RollCallMark.create!(tenant_id: evacuation.tenant_id, evacuation: evacuation, key.to_s.delete_suffix("_id") => subject,
                                  marked_safe_at: Time.current, marked_by: context.user, assembly_point: point)
      [ mark, true ]
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
      # Marquage simultané (autre serveur sans le verrou, par exemple) : la validation ou l'index unique a tranché ;
      # la marque existante est rendue. Toute autre invalidité est relevée.
      raise if e.is_a?(ActiveRecord::RecordInvalid) && RollCallMark::SUBJECTS.none? { |name| e.record.errors.of_kind?(:"#{name}_id", :taken) }

      [ RollCallMark.find_by!(evacuation_id: evacuation.id, key => subject.id), false ]
    end

    # Colonne de la marque d'appel qui désigne cette personne.
    def subject_key(subject)
      case subject
      when CheckIn then :check_in_id
      when SiteStaff then :site_staff_id
      else :employee_presence_id
      end
    end

    # Passage d'un visiteur, présence d'un employé (OPT-02) ou employé déclaré actif (V2-1) de la liste de cette évacuation
    # (même site, entité du site, pas parti avant son début ; présence arrivée dans les 24 h qui précèdent), par son
    # identifiant public ; nil sinon.
    def listed_subject(evacuation, public_id)
      ids = site_tenant_ids(evacuation.site)
      check_in = CheckIn.find_by(public_id: public_id.to_s, site_id: evacuation.site_id, tenant_id: ids)
      return listed_check_ins(CheckIn.where(id: check_in.id), evacuation).first if check_in

      # Employé déclaré de la liste de cette évacuation : sa photo, ou déclaré actif depuis son début (URG-06).
      staff = SiteStaff.find_by(public_id: public_id.to_s, site_id: evacuation.site_id, tenant_id: ids)
      return staff if staff && (EvacuationStaff.exists?(evacuation_id: evacuation.id, site_staff_id: staff.id) || (staff.active && staff.deactivated_at.nil?))
      return nil if staff

      since = evacuation.started_at - EmployeePresence::OPEN_WINDOW
      presence = EmployeePresence.find_by(public_id: public_id.to_s, site_id: evacuation.site_id, tenant_id: ids, arrived_at: since..)
      presence if presence && (presence.left_at.nil? || presence.left_at >= evacuation.started_at)
    end

    # Annule un marquage (erreur de saisie), sous le verrou du site ; rend la trace de la marque retirée (passage,
    # point, heure et auteur de la marque, sans nom de personne) pour l'audit, nil si aucune, :ended si terminée.
    def unmark!(evacuation, check_in_public_id)
      with_site_lock(evacuation.site) do
        ActsAsTenant.without_tenant do
          next :ended if Evacuation.where(id: evacuation.id).where.not(ended_at: nil).exists?

          subject = CheckIn.find_by(public_id: check_in_public_id.to_s, site_id: evacuation.site_id) ||
                    EmployeePresence.find_by(public_id: check_in_public_id.to_s, site_id: evacuation.site_id) ||
                    SiteStaff.find_by(public_id: check_in_public_id.to_s, site_id: evacuation.site_id)
          key = subject_key(subject)
          mark = subject && RollCallMark.includes(:marked_by).find_by(evacuation_id: evacuation.id, key => subject.id)
          next nil if mark.nil?

          trace = { "check_in" => subject.public_id, "point" => mark.assembly_point,
                    "marked_at" => mark.marked_safe_at.iso8601, "marked_by" => mark.marked_by&.public_id }
          RollCallMark.where(id: mark.id).delete_all
          trace
        end
      end
    end

    def with_site_lock(site)
      conn = Evacuation.connection
      name = "seuil_evacuation_site_#{site.id}"
      locked = conn.select_value("SELECT GET_LOCK(#{conn.quote(name)}, 5)").to_i == 1
      raise "verrou de l'évacuation indisponible" unless locked

      yield
    ensure
      conn.execute("SELECT RELEASE_LOCK(#{conn.quote(name)})") if locked
    end
  end
end
