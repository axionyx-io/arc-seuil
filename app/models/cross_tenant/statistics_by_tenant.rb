# frozen_string_literal: true

module CrossTenant
  # Ventilation des statistiques PAR ENTITÉ (STA-01, tour du CDC du 28/11, lot B), seul chemin de lecture des compteurs
  # d'autres entités pour l'écran Statistiques (relecture humaine) :
  # - seules les entités (actives) où l'utilisateur a lui-même un rôle (CrossTenant::Authentication, source du choix
  #   d'entité) et où ses rôles donnent stats.read : jamais une entité qu'il ne pourrait pas choisir et lire lui-même ;
  # - chacune est lue sous SA portée (ActsAsTenant.with_tenant), comme s'il l'avait choisie ; site filtré : seules les
  #   entités présentes sur ce site ;
  # - compteurs seulement (visites, arrivées), aucun nom d'hôte ni de visiteur ;
  # - dès qu'une autre entité que l'entité courante est incluse, la lecture est journalisée (cross_tenant.read, portée
  #   « statistics », identifiants des entités seulement).
  module StatisticsByTenant
    module_function

    def rows(user:, current_tenant:, from:, to:, site:, current_totals:)
      tenants = CrossTenant::Authentication.tenants_for(user).to_a.select do |tenant|
        tenant == current_tenant || AuthContext.new(user, tenant).can?(Seuil::Permissions::STATS_READ)
      end
      rows = tenants.filter_map do |tenant|
        next { name: tenant.name, current: true, visits: current_totals["visits"], arrivals: current_totals["arrivals"] } if tenant == current_tenant

        ActsAsTenant.with_tenant(tenant) do
          sites = site ? tenant.sites.where(id: site.id).to_a : tenant.sites.to_a
          next if sites.empty?

          stats = Statistics.period_rows(from, to, sites: sites)
          { name: tenant.name, current: false, visits: stats.sum { |r| r[:visits] }, arrivals: stats.sum { |r| r[:arrivals] }, id: tenant.id }
        end
      end
      others = rows.filter_map { |row| row.delete(:id) }
      if others.any?
        # Une ligne par session, période et périmètre pendant 15 min (CrossTenant::ReadJournal).
        CrossTenant::ReadJournal.record(subject: site || current_tenant, tenants: ([ current_tenant.id ] + others).sort, scope: "statistics",
                                        detail: { "period" => { "from" => from.to_date.iso8601, "to" => to.to_date.iso8601 } })
      end
      rows
    end
  end
end
