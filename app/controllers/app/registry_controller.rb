# frozen_string_literal: true

module App
  # Registre d'un site (REC-01) : visites du jour (ou d'une date choisie, heure du site) de l'entité courante et,
  # sur un accueil commun qui l'a activé, des autres entités du site (CrossTenant::SiteRegistry) ; filtres statut,
  # entité, hôte ; lecture seule, 50 lignes par page. Seules les visites de l'entité courante portent un identifiant.
  # Bornes (G5 PC1) : dates à un an au plus de part et d'autre d'aujourd'hui ; les visites des AUTRES entités
  # seulement à 7 jours au plus (registre d'accueil, pas d'historique) ; 20 pages ; débit limité (rack_attack.rb).
  class RegistryController < BaseController
    PER_PAGE = 50
    MAX_PAGE = 20
    OWN_WINDOW_DAYS = 366
    SHARED_WINDOW_DAYS = 7

    def show
      authorize :registry, :show?
      sites = current_tenant.sites.includes(site_tenants: :tenant).order(:name).to_a
      site = params[:site].present? ? sites.find { |s| s.public_id == params[:site].to_s } : default_site(sites)
      raise ActiveRecord::RecordNotFound if site.nil? && params[:site].present?
      return render(json: { sites: [], rows: [] }) if site.nil?

      date = parse_date(site)
      today = Time.current.in_time_zone(site.zone).to_date
      if (date - today).abs > OWN_WINDOW_DAYS
        return render(json: { error: "invalid", details: [ t("app.registry.out_of_window") ] }, status: :unprocessable_content)
      end

      shared = (date - today).abs <= SHARED_WINDOW_DAYS
      rows = CrossTenant::SiteRegistry.rows(site, pundit_user, on: date, include_shared: shared)
      filtered = filter(rows)
      page = params[:page].to_i.clamp(1, MAX_PAGE)
      page_rows = filtered.slice((page - 1) * PER_PAGE, PER_PAGE).to_a
      photo_ids = photo_check_ins(page_rows)
      render json: {
        sites: sites.map { |s| { public_id: s.public_id, name: s.name } },
        site: { public_id: site.public_id, name: site.name, time_zone: site.time_zone, shared: site.shared?,
                entrances: site.entrance_list.map { |e| { key: e["key"], name: site.entrance_name(e["key"]) } } },
        date: date.iso8601, today: date == today, shared_hidden: !shared, auto_departures_yesterday: auto_departures_yesterday(site, date, today), tenants: rows.map(&:tenant_name).uniq, hosts: rows.map(&:host_name).uniq.sort,
        total: filtered.size, page: page, more: filtered.size > page * PER_PAGE, server_time: Time.current.iso8601(3),
        rows: page_rows.map { |row| row_json(row, site.zone).merge(photo: photo_ids.include?(row.check_in_id)) }
      }
    end

    private

    # Bandeau du registre du jour (REC-08) : départs automatiques de la veille au soir, entité courante seulement.
    def auto_departures_yesterday(site, date, today)
      return 0 unless date == today

      CheckIn.where(site: site, departure_origin: AutoCheckout::ORIGIN, left_at: (today - 1).in_time_zone(site.zone).all_day).count
    end

    def parse_date(site)
      Date.iso8601(params[:date].to_s)
    rescue Date::Error
      Time.current.in_time_zone(site.zone).to_date
    end

    # Passages de l'entité courante qui ont une photo consentie (KIO-11), pour la seule réception (badges.manage).
    def photo_check_ins(rows)
      return Set.new unless policy(CheckIn).create?

      ids = rows.select(&:own).filter_map(&:check_in_id)
      CheckIn.where(public_id: ids).joins(:photo_attachment).pluck(:public_id).to_set
    end

    def filter(rows)
      rows = rows.select { |r| r.status == params[:status] } if Visit::STATUSES.include?(params[:status].to_s)
      rows = rows.select { |r| r.tenant_name == params[:tenant] } if params[:tenant].present?
      rows = rows.select { |r| r.host_name == params[:host] } if params[:host].present?
      # ADM-16 : passages arrivés à cette entrée, plus ceux dont l'entrée est inconnue (même règle que la liste d'urgence).
      rows = rows.select { |r| r.arrived_at && (r.entrance.nil? || r.entrance == params[:entrance].to_s) } if params[:entrance].present?
      rows
    end

    def row_json(row, zone)
      { tenant: row.tenant_name, own: row.own, visit_id: row.visit_id, participation_id: row.participation_id,
        check_in_id: row.check_in_id, visitor: row.visitor_name, company: row.company,
        host: row.host_name, visitor_type: row.visitor_type, status: row.status, participants: row.participants, people: row.people,
        scheduled_at: row.scheduled_at.in_time_zone(zone).iso8601, arrived_at: row.arrived_at&.in_time_zone(zone)&.iso8601,
        left_at: row.left_at&.in_time_zone(zone)&.iso8601, origin: row.origin, departure_origin: row.departure_origin,
        duration_min: row.duration_min, entrance: row.entrance, late: Visit.late?(row.status, row.scheduled_at, row.duration_min),
        badge_number: row.badge_number }
    end
  end
end
