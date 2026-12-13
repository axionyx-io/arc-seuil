# frozen_string_literal: true

module CrossTenant
  # Registre d'un site (REC-01). Seul chemin autorisé pour lire les visites d'autres entités d'un accueil commun :
  # - le registre de l'entité courante est ouvert à qui lit toutes ses visites (visits.read_all) ou son registre
  #   de site (registry.read_site) ;
  # - les visites des AUTRES entités du site s'y ajoutent seulement (Q-L2-1, décision par défaut) si l'acteur a
  #   registry.read_site dans l'entité courante, si l'entité courante a activé le « registre partagé » sur ce site,
  #   et pour les seules entités qui l'ont activé elles aussi (réglage de chaque administrateur) ;
  # - jamais un site que l'entité courante ne dessert ; lecture seule ; toute lecture qui inclut une autre entité
  #   est journalisée (cross_tenant.read : site et entités, aucun nom ; une ligne par session, écran et périmètre
  #   pendant 15 min, CrossTenant::ReadJournal).
  # Les lignes sont des objets de valeur construits sous la portée levée : rien n'est chargé paresseusement après.
  # Seules les lignes de l'entité courante portent des identifiants (visite, participation, passage ouvert : REC-04).
  module SiteRegistry
    # people : personnes que la ligne représente (groupe compris, même règle que CrossTenant::Emergency.group_people).
    Row = Data.define(:tenant_name, :own, :visit_id, :participation_id, :check_in_id, :visitor_name, :company, :host_name, :visitor_type,
                      :scheduled_at, :status, :arrived_at, :left_at, :origin, :participants, :departure_origin,
                      :duration_min, :entrance, :people, :badge_number) do
      # Champ du lot C par défaut à nil.
      def initialize(badge_number: nil, **fields) = super
    end
    # people : personnes représentées, groupe compris (même règle que la liste d'urgence, CrossTenant::Emergency).
    PresenceRow = Data.define(:tenant_name, :own, :check_in_id, :visitor_name, :company, :host_name, :visitor_type,
                              :arrived_at, :origin, :participants, :badge, :wifi, :people, :badge_number, :badge_duplicate) do
      # Champs du lot C par défaut : aucun numéro, aucun doublon.
      def initialize(badge_number: nil, badge_duplicate: false, **fields) = super
    end

    module_function

    def allowed?(site, context)
      tenant_ids(site, context).any?
    end

    # Entités dont l'acteur lit le registre sur ce site, l'entité courante en premier.
    def tenant_ids(site, context)
      tenant = context.tenant
      return [] if tenant.nil? || !site.served_by?(tenant)
      return [] unless context.any?(Seuil::Permissions::VISITS_READ_ALL, Seuil::Permissions::REGISTRY_READ_SITE)

      shared_ids(site, context)
    end

    # Lignes du registre (une par visiteur d'une visite prévue ce jour-là, heure du site), triées par heure.
    # include_shared: false limite à l'entité courante (date hors de la fenêtre du registre partagé).
    def rows(site, context, on:, include_shared: true)
      ids = tenant_ids(site, context)
      ids = ids.first(1) unless include_shared
      return [] if ids.empty?

      journal!(site, context, ids, "site_registry", "day" => on.iso8601) if ids.size > 1
      ActsAsTenant.without_tenant { build_rows(site, ids, on, context.tenant) }
    end

    # Présents (REC-02) : entité courante pour presence.read_all ou presence.read_own (l'hôte ne verra que ses
    # visiteurs), plus les entités de l'accueil commun partagé pour presence.read_all + registry.read_site.
    def presence_tenant_ids(site, context)
      tenant = context.tenant
      return [] if tenant.nil? || !site.served_by?(tenant)
      return [] unless context.any?(Seuil::Permissions::PRESENCE_READ_ALL, Seuil::Permissions::PRESENCE_READ_OWN)
      return [ tenant.id ] unless context.can?(Seuil::Permissions::PRESENCE_READ_ALL)

      shared_ids(site, context)
    end

    # Visiteurs « à soi » en presence.read_own : ceux de l'utilisateur (comportement inchangé), et ceux des hôtes qui lui
    # délèguent, SEULEMENT dans l'entité courante, où la délégation est posée (G5 Axionyx du 13/11, MEDIUM : un délégant
    # aussi hôte dans une autre entité du site n'expose jamais ses visiteurs de cette entité à l'assistant).
    def own_visitors(context)
      visits = Visit.arel_table
      condition = visits[:host_user_id].eq(context.user.id)
      delegators = context.delegator_ids
      return condition if delegators.empty?

      condition.or(CheckIn.arel_table[:tenant_id].eq(context.tenant.id).and(visits[:host_user_id].in(delegators)))
    end

    # Passages encore ouverts du site (REC-02, REC-03) : tous ceux des entités visibles, ou ceux des visiteurs de
    # l'hôte (presence.read_own seul), et de ceux des hôtes qui lui délèguent (assistant, NOT-05). Lecture inter-entités
    # journalisée.
    def presence_rows(site, context)
      ids = presence_tenant_ids(site, context)
      return [] if ids.empty?

      own_only = !context.can?(Seuil::Permissions::PRESENCE_READ_ALL)
      own_condition = own_only ? own_visitors(context) : nil # délégants calculés avant la sortie de portée
      journal!(site, context, ids, "presence") if ids.size > 1
      ActsAsTenant.without_tenant do
        scope = CheckIn.present.where(site_id: site.id, tenant_id: ids)
        scope = scope.joins(:visit).where(own_condition) if own_only
        check_ins = scope.includes(:visitor, :tenant, visit: %i[host_user visitor_type]).order(:arrived_at, :id).to_a
        own_ids = check_ins.select { |c| c.tenant_id == context.tenant.id }.map(&:id)
        badges = Badge.where(check_in_id: own_ids).order(:id).index_by(&:check_in_id) # dernier badge, entité courante seulement
        wifis = WifiCredential.where(check_in_id: own_ids).index_by(&:check_in_id)
        people = CrossTenant::Emergency.group_people(check_ins)
        # V2-13 : numéro de badge saisi et doublons parmi les présents, entité courante seulement.
        duplicated = BadgeNumber.duplicated_ids(check_ins.select { |c| c.tenant_id == context.tenant.id })
        check_ins.map do |check_in|
          own = check_in.tenant_id == context.tenant.id
          PresenceRow.new(tenant_name: check_in.tenant.name, own: own, check_in_id: own ? check_in.public_id : nil,
                          visitor_name: check_in.visitor.full_name, company: check_in.shown_company,
                          host_name: check_in.visit.host_user.name, visitor_type: check_in.visit.visitor_type.name,
                          arrived_at: check_in.arrived_at, origin: check_in.origin, participants: check_in.visit.participants_count,
                          badge: own ? badges[check_in.id] : nil, wifi: own ? wifis[check_in.id] : nil, people: people.fetch(check_in.id, 1),
                          badge_number: own ? check_in.badge_number : nil, badge_duplicate: duplicated.include?(check_in.id))
        end
      end
    end

    def shared_ids(site, context)
      tenant = context.tenant
      own = [ tenant.id ]
      return own unless context.can?(Seuil::Permissions::REGISTRY_READ_SITE) && shared_registry?(site.site_tenant_for(tenant))

      own + site.site_tenants.includes(:tenant).reject { |st| st.tenant_id == tenant.id }
                .select { |st| st.tenant.active && shared_registry?(st) }.map(&:tenant_id)
    end

    def shared_registry?(site_tenant)
      site_tenant.present? && site_tenant.site_settings.shared_registry
    end

    def build_rows(site, ids, on, tenant)
      participations = VisitVisitor.joins(:visit).where(visits: { site_id: site.id, tenant_id: ids })
                                   .merge(Visit.on_day(on, site.time_zone))
                                   .includes(:visitor, visit: %i[host_user visitor_type tenant]).order("visits.scheduled_at", :id).to_a
      passages = CheckIn.where(visit_id: participations.map(&:visit_id).uniq).order(:arrived_at)
                        .group_by { |c| [ c.visit_id, c.visitor_id ] }
      # Une visite de N participants listée par k participations vaut N : la première porte le reste du groupe.
      people = participations.group_by(&:visit_id).each_with_object({}) do |(_, links), counts|
        total = [ links.first.visit.participants_count.to_i, links.size ].max
        links.each_with_index { |link, index| counts[link.id] = index.zero? ? total - links.size + 1 : 1 }
      end
      participations.map do |vv|
        visit = vv.visit
        last = passages[[ visit.id, vv.visitor_id ]]&.last
        own = visit.tenant_id == tenant.id
        Row.new(tenant_name: visit.tenant.name, own: own, visit_id: own ? visit.public_id : nil,
                participation_id: own ? vv.public_id : nil, check_in_id: own && last && last.left_at.nil? ? last.public_id : nil,
                # Visite signée purgée (RGPD-02, ADR-0025 A.2) : gardée comme preuve, sans plus aucun nom.
                visitor_name: visit.anonymized? ? RetentionPurge::ANONYMOUS : vv.visitor.full_name,
                company: visit.anonymized? ? nil : vv.visitor.company,
                host_name: visit.anonymized? ? RetentionPurge::ANONYMOUS : visit.host_user.name,
                # Visite à approuver (VIS-16) : dite telle, jamais « attendue » (audit neutre du 26/11).
                visitor_type: visit.visitor_type.name, scheduled_at: visit.scheduled_at,
                status: visit.status == VisitApproval::STATUS ? VisitApproval::STATUS : vv.status,
                arrived_at: last&.arrived_at, left_at: last&.left_at, origin: last&.origin,
                participants: visit.participants_count, departure_origin: last&.departure_origin,
                duration_min: visit.duration_min, entrance: last && site.known_entrance_key(last.entrance_key), people: people.fetch(vv.id, 1),
                badge_number: own ? last&.badge_number : nil)
      end
    end

    # Une ligne par session, écran, jour et périmètre lus, renouvelée après 15 min (CrossTenant::ReadJournal).
    def journal!(site, context, ids, scope, detail = {})
      CrossTenant::ReadJournal.record(subject: site, tenants: ids, scope: scope, detail: detail, tenant: context.tenant, actor: context.user)
    end
  end
end
