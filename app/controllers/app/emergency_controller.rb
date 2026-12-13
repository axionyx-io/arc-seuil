# frozen_string_literal: true

module App
  # Liste d'urgence d'un site (URG-01) et état de l'évacuation en cours (URG-02, URG-04) : pendant une évacuation,
  # toutes les entités du site (Q-L2-2, CrossTenant::Emergency) ; sinon l'entité courante. Admin, réception, sécurité.
  # PDF imprimable (URG-05) : généré par le serveur seul, sans aucun adaptateur (DISP-02 : Exos, messagerie, Wi-Fi
  # coupés n'y changent rien) ; pour evacuation.manage ou export.emergency (Q-L2-9 : copie hors ligne du poste
  # d'accueil, renouvelée toutes les 15 min par la page) ; journalisé (export.created), jamais en cache HTTP.
  class EmergencyController < BaseController
    def show
      if request.format.pdf?
        authorize Evacuation, :emergency_pdf?
      else
        authorize Evacuation, :index?
      end
      sites = current_tenant.sites.includes(site_tenants: :tenant).order(:name).to_a
      site = params[:site].present? ? sites.find { |s| s.public_id == params[:site].to_s } : default_site(sites)
      raise ActiveRecord::RecordNotFound if site.nil? && params[:site].present?
      return render(json: { sites: [], rows: [] }) if site.nil?

      evacuation = CrossTenant::Emergency.ongoing(site)
      rows = CrossTenant::Emergency.roster(site, pundit_user, evacuation: evacuation)
      # ADM-16 : liste d'une seule entrée, au choix (les compteurs et le PDF suivent le filtre). Une personne sans entrée
      # connue (employé pointé, entrée supprimée ou clé d'avant les entrées : Site#known_entrance_key) figure sur CHAQUE
      # entrée : jamais oubliée d'une liste d'urgence. La liste non filtrée reste toujours disponible.
      entrance = site.entrance(params[:entrance]) && params[:entrance].to_s
      rows = rows.select { |row| row.entrance.nil? || row.entrance == entrance } if entrance
      return send_pdf(site, evacuation, rows) if request.format.pdf?

      render json: {
        sites: sites.map { |s| { public_id: s.public_id, name: s.name } },
        site: { public_id: site.public_id, name: site.name, time_zone: site.time_zone,
                assembly_points: site.assembly_point_list.map { |p| { key: p["key"], name: site.assembly_point_name(p["key"]) } },
                entrances: site.entrance_list.map { |e| { key: e["key"], name: site.entrance_name(e["key"]) } } },
        entrance: entrance,
        evacuation: CrossTenant::Emergency.status(evacuation)&.to_h,
        # URG-07 : SMS d'évacuation proposé si au moins une entité du site a sa passerelle reliée (jamais une simulation en
        # production) ; chaque visiteur le reçoit par celle de SON entité (revue 09f29c2, LOW).
        # Lu sur le réglage seul : la liste d'urgence n'appelle aucun adaptateur (DISP-02, emergency_pdf_spec).
        sms_available: CrossTenant::Emergency.sms_tenant_ids(site, screen: true).any? || CrossTenant::Emergency.platform_sms_fallback?(screen: true),
        # Instance de démonstration : SMS SIMULÉS, dit à l'écran (audit neutre du 26/11) ; lu sur le réglage seul (DISP-02).
        sms_simulated: Seuil::Demo.enabled? && Seuil::Adapters.name_for(:sms, tenant: current_tenant) == "fake",
        # Démonstration, SMS remis par e-mail (Sms::DemoEmail, refonte visuelle 27/11, point 18) : l'écran le dit et montre
        # l'aperçu du SMS d'évacuation (texte fixe de la liste blanche, sans donnée personnelle) ; réglage seul (DISP-02).
        sms_demo_email: Seuil::Adapters.demo_email_sms?(tenant: current_tenant),
        # Dernière évacuation terminée du site (7 jours), pour son rapport (URG-06).
        last_ended: last_ended(site),
        counts: counts(rows), server_time: Time.current.iso8601(3),
        rows: rows.map { |row| row_json(row, site) }
      }.merge(demo_sms_preview(site, evacuation))
    end

    private

    # Exercice ouvert : l'aperçu montre le texte de l'exercice, celui qui part (relecture du PDF du 28/11, 3.10).
    def demo_sms_preview(site, evacuation)
      return {} unless Seuil::Adapters.demo_email_sms?(tenant: current_tenant)

      { sms_demo_preview: SmsText.render("sms.evacuation", { site: site, drill: evacuation&.drill }, locale: I18n.locale) }
    end

    def last_ended(site)
      return nil unless pundit_user.can?(Seuil::Permissions::EVACUATION_MANAGE)

      last = CrossTenant::Emergency.last_ended(site)
      last && { public_id: last.public_id, drill: last.drill, ended_at: last.ended_at.iso8601 }
    end

    def send_pdf(site, evacuation, rows)
      now = Time.current
      zone = site.zone
      # V2-13 : colonne « Badge n° » dès qu'un numéro est saisi ou que l'entité est en mode « numéro ».
      badge_column = current_tenant.badge_mode == "number" || rows.any?(&:badge_number)
      cells = rows.map do |r|
        state = if r.marked_at then t("emergency_pdf.safe", point: site.assembly_point_name(r.mark_point) || r.mark_point)
        elsif r.left_at then t("emergency_pdf.left", time: I18n.l(r.left_at.in_time_zone(zone), format: :short))
        elsif evacuation then t("emergency_pdf.missing")
        else ""
        end
        cells = [ r.tenant_name, roster_name(r), r.company, r.host_name || t("emergency_pdf.employee"), arrival_cell(r, zone), state ]
        badge_column ? cells.insert(2, r.badge_number.presence || "—") : cells
      end
      headers = t("emergency_pdf.headers")
      headers = headers.dup.insert(2, t("emergency_pdf.badge")) if badge_column
      banner = evacuation && (evacuation.drill ? t("emergency_pdf.drill_banner") : t("emergency_pdf.real_banner"))
      footer = evacuation && t("emergency_pdf.started", time: I18n.l(evacuation.started_at.in_time_zone(zone), format: :long))
      pdf = RosterPdf.new(title: t("emergency_pdf.title"), site: site, generated_at: now, headers: headers,
                          rows: cells, banner: banner, footer: footer, count: rows.sum(&:people)).render
      record_export(site, rows.size)
      response.headers["Cache-Control"] = "no-store"
      # En millisecondes (passe WebKit du 28/11) : la page en tire la durée de vie de la copie (échéance − génération),
      # rapportée à l'horloge du poste, sans marge de troncature.
      response.headers["X-Seuil-Generated-At"] = now.iso8601(3)
      # Affichés (décodés) par la page hors ligne ; coupés AVANT l'encodage, jamais au milieu d'une séquence %XX.
      response.headers["X-Seuil-Site"] = ERB::Util.url_encode(site.name.first(80))
      response.headers["X-Seuil-Tenant"] = ERB::Util.url_encode(current_tenant.name.first(80))
      response.headers["X-Seuil-Offline-Expires-At"] = offline_expiry(now, zone).iso8601(3)
      send_data pdf, filename: "liste-urgence-#{now.in_time_zone(zone).strftime('%Y%m%d-%H%M')}.pdf", type: "application/pdf",
                     disposition: "inline"
    end

    # Copie hors ligne (DISP-03), relue par le poste toutes les 15 min : action distincte, au plus une ligne par compte et
    # par site sur OFFLINE_AUDIT_WINDOW (revue du 12/11, T19 : 210 lignes sur 384 noyaient le journal). Un export voulu
    # par l'utilisateur reste un « export.created » à chaque fois.
    OFFLINE_AUDIT_WINDOW = 15.minutes

    # La liste d'urgence passe avant sa ligne d'audit (résilience, décision à confirmer par Axionyx) : si le journal ne
    # peut pas s'écrire (disque plein, base en lecture seule, verrou de chaîne), le PDF est servi quand même et l'échec
    # part au journal JSON (action et site public, sans donnée personnelle) pour être rapproché après la panne. Seule
    # exception à la règle « toute action sensible est journalisée », limitée à cet export de sécurité des personnes.
    def record_export(site, count)
      write_export_audit(site, count)
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.error({ event: "audit.write_failed", action: params[:offline].present? ? "emergency.offline_copy" : "export.created",
                           site: site.public_id, user: current_user.public_id, rows: count, error: e.class.name }.to_json)
    end

    def write_export_audit(site, count)
      unless params[:offline].present?
        return Seuil::Audit.record("export.created", subject: site, after: { "type" => "emergency", "format" => "pdf", "rows" => count })
      end
      return if AuditEvent.where(action: "emergency.offline_copy", actor: current_user, subject: site)
                          .where(occurred_at: OFFLINE_AUDIT_WINDOW.ago..).exists?

      Seuil::Audit.record("emergency.offline_copy", subject: site, after: { "format" => "pdf", "rows" => count })
    end

    # Durée de vie de la copie hors ligne (G5 PC3) : OFFLINE_TTL au plus, jamais au-delà de la fin de journée du site.
    OFFLINE_TTL = 8.hours

    def offline_expiry(now, zone)
      [ now + OFFLINE_TTL, now.in_time_zone(zone).end_of_day ].min
    end

    # En personnes, groupes compris (audit neutre du 26/11 : un groupe de 6 comptait pour 1).
    def counts(rows)
      total = rows.sum(&:people)
      safe = rows.select { |r| r.marked_at || r.left_at }.sum(&:people)
      { total: total, safe: safe, missing: total - safe, left: rows.select(&:left_at).sum(&:people) }
    end

    def row_json(row, site)
      zone = site.zone
      { tenant: row.tenant_name, check_in_id: row.check_in_id, visitor: row.visitor_name, company: row.company, host: row.host_name, employee: row.employee?,
        phone_masked: row.phone_masked, phone_source: row.phone_source,
        badge_number: row.badge_number,
        participants: row.participants, people: row.people, entrance: row.entrance, arrived_at: row.arrived_at&.in_time_zone(zone)&.iso8601, left_at: row.left_at&.in_time_zone(zone)&.iso8601,
        mark: row.marked_at && { point: row.mark_point, point_name: site.assembly_point_name(row.mark_point), marked_at: row.marked_at.in_time_zone(zone).iso8601,
                                 marked_by: row.marked_by } }
    end

    # Employé déclaré (V2-1) : aucune heure d'arrivée, « déclaré sur le site » à la place.
    def arrival_cell(row, zone)
      row.arrived_at ? I18n.l(row.arrived_at.in_time_zone(zone), format: :short) : t("emergency_pdf.declared")
    end

    # Sans site demandé : celui où une évacuation est en cours, sinon le site par défaut de l'entité (comme le registre et
    # « Sur site »), sinon le premier (démo du 12/11/2026 : l'écran ouvrait le premier site par ordre alphabétique).
    def default_site(sites)
      sites.find { |s| CrossTenant::Emergency.ongoing(s) } || super
    end
  end
end
