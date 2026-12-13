# frozen_string_literal: true

module App
  # Tableau de bord des statistiques de l'entité (STA-01 à 05), pour stats.read (administrateur, CDC §4.1) : période
  # 7 j, 30 j, 6 mois ou personnalisée (2 ans au plus), site facultatif ; export CSV des agrégats par jour, site et type
  # (aucune ligne nominative, ni visiteur ni hôte), journalisé. Données de l'entité courante, plus la ventilation « par
  # entité » (STA-01, tour du CDC du 28/11) limitée aux entités où l'utilisateur détient lui-même stats.read.
  class StatisticsController < BaseController
    PRESETS = { "7d" => 7, "30d" => 30, "6m" => 183 }.freeze
    MAX_SPAN = 731

    def show
      authorize current_tenant, :stats?
      from, to, refused = period
      return invalid_period(refused) if from.nil?

      site = params[:site].present? ? current_tenant.sites.find_by_public_id!(params[:site]) : nil
      return export(from, to, site) if request.format.csv?

      report = Statistics.report(from, to, site: site)
      render json: report.merge(by_tenant: CrossTenant::StatisticsByTenant.rows(user: current_user, current_tenant: current_tenant, from: from, to: to,
                                                                                   site: site, current_totals: report[:totals]),
                                sites: current_tenant.sites.order(:name).map { |s| { public_id: s.public_id, name: s.name } })
    end

    # Heures de présence des intervenants par entreprise (STA-05), même période et même site ; CSV journalisé.
    def contractors
      authorize current_tenant, :stats?
      from, to, refused = period
      return invalid_period(refused) if from.nil?

      sites = params[:site].present? ? [ current_tenant.sites.find_by_public_id!(params[:site]) ] : current_tenant.sites.to_a
      return render(json: ContractorHours.report(from, to, sites: sites)) unless request.format.csv?

      # Heures à la décimale de la langue : « 0,6 » en français et en allemand, lu comme un
      # nombre par un tableur réglé dans cette langue (séparateur « ; »), « 0.6 » en anglais.
      cells = ContractorHours.cells(from, to, sites: sites).map do |row|
        row.each_with_index.map { |cell, i| i == 4 ? ActiveSupport::NumberHelper.number_to_rounded(cell, precision: 1, locale: I18n.locale) : cell }
      end
      Seuil::Audit.record("export.created", subject: current_tenant, after: { "type" => "contractor_hours", "format" => "csv", "rows" => cells.size })
      response.headers["Cache-Control"] = "no-store"
      send_data SafeCsv.generate(I18n.t("exports.contractor_hours.headers"), cells),
                filename: "heures-intervenants-#{from.iso8601}-#{to.iso8601}.csv", type: "text/csv; charset=utf-8", disposition: "attachment"
    end

    private

    # [début, fin] ; ou [nil, nil, raison] quand la période est refusée (raison dite à l'écran, point 21 du 27/11).
    def period
      # Jour courant au fuseau du site choisi (sinon du site par défaut de l'entité), jamais la date UTC (29/11).
      site = params[:site].present? ? current_tenant.sites.find_by(public_id: params[:site]) : nil
      today = Statistics.local_today([ site || default_site(current_tenant.sites.to_a) ].compact)
      if params[:from].present? || params[:to].present?
        from = Date.iso8601(params[:from].to_s)
        to = Date.iso8601(params[:to].to_s)
        return [ nil, nil, :future ] if to > today
        return [ nil, nil, :order ] if to < from
        return [ nil, nil, :span ] if (to - from).to_i > MAX_SPAN
      else
        to = today
        from = today - (PRESETS.fetch(params[:range].to_s, 30) - 1)
      end
      [ from, to ]
    rescue Date::Error
      [ nil, nil, :format ]
    end

    def invalid_period(reason)
      render json: { error: "invalid_period", details: [ t("app.statistics.period_errors.#{reason}") ] }, status: :unprocessable_content
    end

    def export(from, to, site)
      cells, csv = StatisticsExport.csv(from, to, sites: site ? [ site ] : current_tenant.sites.to_a)
      Seuil::Audit.record("export.created", subject: current_tenant, after: { "type" => "statistics", "format" => "csv", "rows" => cells.size })
      response.headers["Cache-Control"] = "no-store"
      send_data csv, filename: "statistiques-#{from.iso8601}-#{to.iso8601}.csv", type: "text/csv; charset=utf-8", disposition: "attachment"
    end
  end
end
