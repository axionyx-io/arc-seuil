# frozen_string_literal: true

# Export CSV des agrégats des statistiques (STA-03, STA-06) : une ligne par jour, site et type, compteurs seulement
# (aucune ligne nominative). Partagé par l'écran (StatisticsController) et les exports programmés.
module StatisticsExport
  module_function

  # [lignes, CSV]
  def csv(from, to, sites:)
    rows = Statistics.period_rows(from, to, sites: sites)
    names = { site: Site.where(id: rows.pluck(:site_id)).to_h { |s| [ s.id, s.name ] },
              type: VisitorType.where(id: rows.pluck(:visitor_type_id)).to_h { |t| [ t.id, t.name ] },
              host: User.where(id: rows.pluck(:host_user_id).compact).to_h { |u| [ u.id, u.name ] } }
    # Hôte et entité, comme l'écran (« Par hôte », « Par entité ») (contrôle du 28/11).
    tenant = ActsAsTenant.current_tenant&.name
    grouped = rows.group_by { |r| [ r[:day], r[:site_id], r[:visitor_type_id], r[:host_user_id] ] }.sort_by { |(day, _), _| day }
    cells = grouped.map do |(day, site_id, type_id, host_id), list|
      [ day.iso8601, names[:site][site_id], names[:type][type_id], names[:host][host_id] || "—", tenant ] +
        DailyStat::COUNTERS.map { |c| list.sum { |r| r[c.to_sym] } }
    end
    [ cells, SafeCsv.generate(I18n.t("exports.statistics.headers"), cells) ]
  end
end
