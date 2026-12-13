# frozen_string_literal: true

module App
  # « Qui est sur site » (REC-02) : passages encore ouverts d'un site. Réception, sécurité, administrateur : tous les
  # présents de l'entité (et de l'accueil commun partagé, Q-L2-1) ; hôte : ses seuls visiteurs. La vue Vue se
  # rafraîchit sur le signal de PresenceChannel, ou toutes les 5 s si le WebSocket tombe.
  # Export (REC-03) : même liste filtrée en PDF (A4, horodaté) ou CSV (BOM, formules neutralisées), pour
  # export.presence ou export.all ; journalisé (export.created : type, format, nombre, jamais de nom), non mis en cache.
  class PresenceController < BaseController
    def show
      authorize CheckIn, :index?
      authorize CheckIn, :export? if request.format.pdf? || request.format.csv?
      sites = current_tenant.sites.includes(site_tenants: :tenant).order(:name).to_a
      site = params[:site].present? ? sites.find { |s| s.public_id == params[:site].to_s } : default_site(sites)
      raise ActiveRecord::RecordNotFound if site.nil? && params[:site].present?
      return render(json: { sites: [], rows: [] }) if site.nil?

      rows = CrossTenant::SiteRegistry.presence_rows(site, pundit_user)
      # Entités proposées au filtre : celles des présents AVANT filtrage, comme au registre (sinon, l'entité choisie
      # serait la seule encore proposée, parcours 02/11/2026).
      tenants = rows.map(&:tenant_name).uniq
      rows = rows.select { |r| r.tenant_name == params[:tenant] } if params[:tenant].present?
      # JSON pour tout autre format demandé, comme les autres points de /app (la vue l'appelle sans extension).
      respond_to do |format|
        format.csv { export(site, rows, :csv) }
        format.pdf { export(site, rows, :pdf) }
        format.any { render json: presence_json(sites, site, rows, tenants) }
      end
    end

    private

    def presence_json(sites, site, rows, tenants)
      {
        sites: sites.map { |s| { public_id: s.public_id, name: s.name } },
        # shared : site de plusieurs entités (colonne « Entité » ; décision d'Axionyx du 03/12 00h47).
        site: { public_id: site.public_id, name: site.name, time_zone: site.time_zone, shared: site.shared? },
        tenants: tenants, total: rows.sum(&:people), generated_at: Time.current.iso8601,
        badge_mode: current_tenant.badge_mode, # V2-13
        # Badges dont le retrait échoue (visiteurs souvent déjà partis, donc absents de la liste) : à traiter (G5 PC2).
        badge_alerts: Badge.joins(:check_in).where(check_ins: { site_id: site.id }).where.not(alerted_at: nil)
                           .where.not(sync_state: "deactivated").count,
        rows: rows.map { |row| row_json(row, site.zone) },
        # Kiosques du site qui ne répondent plus (ADM-11) : pour la réception seulement.
        kiosks_offline: pundit_user.can?(Seuil::Permissions::PRESENCE_READ_ALL) ? kiosk_alerts(site) : []
      }
    end

    def kiosk_alerts(site)
      Kiosk.offline_alerts(site).map { |k| { name: k.name, since: k.last_seen_at.in_time_zone(site.zone).iso8601 } }
    end

    def export(site, rows, format)
      now = Time.current
      columns = I18n.t("exports.presence.headers")
      # V2-13 : colonne « Badge n° » en mode « numéro » de l'entité.
      badge_column = current_tenant.badge_mode == "number"
      columns = columns + [ I18n.t("exports.presence.badge") ] if badge_column
      cells = rows.map do |r|
        row = [ r.tenant_name, group_name(r.visitor_name, r.people), r.company, r.host_name, r.visitor_type, I18n.l(r.arrived_at.in_time_zone(site.zone), format: :short) ]
        badge_column ? row + [ r.badge_number.presence || "—" ] : row
      end
      Seuil::Audit.record("export.created", subject: site, after: { "type" => "presence", "format" => format.to_s, "rows" => rows.size })
      response.headers["Cache-Control"] = "no-store"
      filename = "#{I18n.t('exports.presence.filename')}-#{now.in_time_zone(site.zone).strftime('%Y%m%d-%H%M')}.#{format}"
      if format == :csv
        send_data SafeCsv.generate(columns, cells), filename: filename, type: "text/csv; charset=utf-8", disposition: "attachment"
      else
        pdf = RosterPdf.new(title: I18n.t("exports.presence.title"), site: site, generated_at: now, headers: columns, rows: cells,
                            count: rows.sum(&:people)).render
        send_data pdf, filename: filename, type: "application/pdf", disposition: "attachment"
      end
    end

    def row_json(row, zone)
      { tenant: row.tenant_name, own: row.own, check_in_id: row.check_in_id, visitor: row.visitor_name, company: row.company,
        host: row.host_name, visitor_type: row.visitor_type, participants: row.participants, people: row.people, origin: row.origin,
        # V2-13 : hors mode « exos », aucune émission Exos montrée (décision 23h55), SAUF un badge déjà émis et peut-être
        # encore actif : badge physique, désactivable à la main (contrôle de code du 03/12, majeur 2).
        arrived_at: row.arrived_at.in_time_zone(zone).iso8601, badge: exos_badge(row.badge, zone),
        badge_number: row.badge_number, badge_duplicate: row.badge_duplicate,
        wifi: row.wifi && { delivery: row.wifi.delivery, sent: row.wifi.sent_at.present?, displayable: row.wifi.delivery == "screen" && row.wifi.usable? } }
    end

    def exos_badge(badge, zone)
      return nil if badge.nil? || (current_tenant.badge_mode != "exos" && !badge.possibly_active?)

      badge_json(badge, zone)
    end

    # État du badge (REC-05/06) : « simulated » quand le simulateur l'a émis (jamais présenté comme un vrai badge) ;
    # « alert » quand la file de reprise a dépassé 24 h sans succès.
    def badge_json(badge, zone)
      return nil if badge.nil?

      { state: badge.sync_state, simulated: badge.simulated?, mode: badge.mode, alert: badge.alerted_at.present?, profile: badge.access_profile,
        cancelled: badge.cancelled_issuance?, # V2-13 : émission annulée, jamais émise (geste réel du 03/12)
        valid_until: badge.valid_until&.in_time_zone(zone)&.iso8601 }
    end
  end
end
