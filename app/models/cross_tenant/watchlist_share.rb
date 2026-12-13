# frozen_string_literal: true

module CrossTenant
  # Liste de surveillance partagée entre les entités d'un même site (SEC-04), seul chemin de lecture des listes d'autres
  # entités (relecture humaine) :
  # - double accord : l'entité visitée ET l'entité partenaire ont chacune activé « shared_watchlist » sur CE site ; le
  #   retrait de l'une coupe le partage aussitôt (rien n'est copié ni gardé) ;
  # - seules les entités actives du site, jamais un autre site ;
  # - rien de la liste partenaire ne sort d'ici : la correspondance seulement (type d'entrée, nature et score de la
  #   correspondance, entité d'origine, empreinte de l'entrée pour éviter les doublons) ;
  # - seules les personnes INTERDITES de l'entité voisine sont signalées, jamais ses VIP (décision d'Axionyx du 16/11
  #   19h21, revue review_3f1293b LOW-3) : la qualité « VIP » reste connue de sa seule entité ;
  # - chaque contrôle qui lit une liste partenaire est journalisé DES DEUX CÔTÉS, sans nom (SEC-03 : toute consultation
  #   d'une liste est tracée) : cross_tenant.read (scope « watchlist_share ») chez l'entité visitée, et
  #   watchlist_share.consulted chez chaque entité dont la liste est lue (site et entité qui consulte ; ni visiteur ni
  #   résultat : l'alerte ne va qu'à l'entité visitée).
  module WatchlistShare
    Match = Data.define(:entry_kind, :match_kind, :score, :source_tenant_id, :entry_digest)

    module_function

    def partners(site, tenant)
      return [] if site.nil? || tenant.nil? || !shared?(site.site_tenant_for(tenant))

      site.site_tenants.includes(:tenant).select { |st| st.tenant_id != tenant.id && st.tenant.active && shared?(st) }.map(&:tenant_id)
    end

    def matches(visitor, site:, tenant:)
      ids = partners(site, tenant)
      return [] if ids.empty?

      Seuil::Audit.record("cross_tenant.read", tenant: tenant, subject: site, after: { "tenants" => ids, "scope" => "watchlist_share" })
      Tenant.where(id: ids).find_each do |partner|
        Seuil::Audit.record("watchlist_share.consulted", tenant: partner, subject: site, after: { "by" => tenant.public_id })
      end
      ActsAsTenant.without_tenant do
        WatchlistCheck.match_entries(visitor, WatchlistEntry.where(tenant_id: ids, kind: "banned").to_a).map do |entry, kind, score|
          Match.new(entry_kind: entry.kind, match_kind: kind, score: score, source_tenant_id: entry.tenant_id,
                    entry_digest: OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, "watchlist_share:#{entry.id}"))
        end
      end
    end

    def shared?(site_tenant)
      site_tenant.present? && site_tenant.site_settings.shared_watchlist
    end
  end
end
