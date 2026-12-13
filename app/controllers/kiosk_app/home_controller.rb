# frozen_string_literal: true

module KioskApp
  # Coquille de l'application Vue du kiosque et état de la tablette (site, entités, langues).
  class HomeController < BaseController
    allow_preview :state
    allow_remote :state # KIO-14

    def show
      @context = state_payload
    end

    def state
      render json: state_payload
    end

    # config_version : empreinte de ce que la tablette a chargé (types, parcours, champs, textes, thème). Une tablette
    # déjà ouverte relit son état quand elle change (audit neutre du 26/11 : un parcours modifié n'était
    # repris qu'en rechargeant la page, et l'arrivée était refusée en silence).
    # Point 18 de la V2 : la tablette dit aussi ce qu'elle affiche (`applied` : son config_version), si un visiteur
    # est en cours de parcours (`busy`) et l'échec éventuel du chargement d'une nouvelle version (`failed`) ; rien de
    # personnel. L'administration en tire l'état par tablette (à jour, en attente : visiteur en cours, hors ligne).
    def heartbeat
      if params.key?(:applied) || params.key?(:busy)
        current_kiosk.report_display!(applied: params[:applied], busy: ActiveModel::Type::Boolean.new.cast(params[:busy]),
                                      failed: params[:failed], releases: params[:releases].presence && Array(params[:releases]))
      else
        current_kiosk.touch_seen!
      end
      render json: { ok: true, kiosk: current_kiosk.public_id, seen_at: current_kiosk.reload.last_seen_at,
                     config_version: state_payload[:config_version] }
    end

    private

    def state_payload
      payload = {
        kiosk: current_kiosk && { public_id: current_kiosk.public_id, name: current_kiosk.name },
        site: { public_id: current_site.public_id, name: current_site.name, time_zone: current_site.time_zone,
                # ADM-16 : entrée de la tablette, au pied de la borne, sur un site à plusieurs entrées (audit neutre du 26/11).
                entrance: kiosk_entrance },
        tenants: kiosk_tenants.map { |tenant| tenant_json(tenant) },
        preview: preview && { visitor_type: preview.visitor_type&.public_id, expires_at: preview.expires_at.iso8601,
                              design: preview.design? },
        # KIO-14 proposé seulement hors installation interne (V2, E3) ; le jumeau du Studio (design) le montre comme la
        # tablette réelle, inactif (V2-17 F, tablette = jumeau).
        remote_allowed: (!preview || preview.design?) && remote_allowed?,
        locale: I18n.locale
      }
      payload.merge(config_version: Digest::SHA256.hexdigest(payload.except(:locale).to_json).first(16))
    end

    def kiosk_entrance
      return nil unless current_kiosk && current_site.multiple_entrances?

      Tenant::SUPPORTED_LOCALES.index_with { |locale| current_site.entrance_name(current_kiosk.entrance_key, locale) }.compact
    end

    # Entité telle que la tablette la présente : thème, textes du site, texte de confidentialité (RGPD-03) et types de
    # visiteurs (KIO-01) ; les
    # fichiers du thème sont servis par /kiosk/theme/asset.
    def tenant_json(tenant)
      site_tenant = current_site.site_tenants.find { |st| st.tenant_id == tenant.id }
      release = KioskPublication.release_for(site_tenant, requested: nil)
      config = KioskConfiguration.new(site_tenant, only_type: preview&.visitor_type, release: release).as_json
      # Point 18 de la V2 : version publiée servie à cette entité (la tablette la renvoie en X-Seuil-Release), et ce que
      # les parts publiées remplacent (apparence, parcours, textes) ; sans version, lecture directe comme avant.
      published = KioskPublication.serve(site_tenant, release: release)
      # Logo et fond : ceux de la version publiée (DECISIONS 03h52), sinon ceux de la fiche (lecture directe d'avant).
      frozen_assets = published.delete(:frozen_assets)
      live_assets = theme_asset_paths(tenant, site_tenant.theme[:assets])
      assets = frozen_assets ? theme_asset_paths(tenant, frozen_assets) : live_assets
      json = { public_id: tenant.public_id, name: tenant.name, colors: tenant.colors, locales: tenant.locales,
        default_locale: tenant.default_locale, theme: config[:theme].merge(assets: assets),
        site_texts: config[:site_texts], site_texts_html: config[:site_texts_html], visitor_types: config[:visitor_types], expected_only: config[:expected_only],
        # RGPD-03 : texte de confidentialité de l'entité, dans chacune de ses langues (repli : langue par défaut).
        privacy: tenant.locales.index_with { |locale| PrivacyNotice.published_text(tenant, locale, site_tenant: site_tenant, release: release) }.compact,
        # Même texte en HTML de NOTRE rendu serveur (V2 point 15 : HtmlRenderer, classes seulement, assaini) : seule source
        # du v-html de la tablette ; `privacy` reste pour une tablette pas encore rechargée.
        privacy_html: tenant.locales.index_with { |locale| PrivacyNotice.published_html(tenant, locale, site_tenant: site_tenant, release: release, kiosk: true) }.compact,
        # KIO-11 : photo proposée (entité qui l'a activée) et texte exact du consentement par langue (son empreinte est
        # gardée avec la photo).
        photo_enabled: tenant.photo_enabled,
        photo_consent: tenant.photo_enabled ? tenant.locales.index_with { |locale| VisitorPhoto.consent_text(tenant, locale) } : {},
        release: release && { id: release.public_id, sha: release.short_sha } }
      frozen = published.delete(:frozen_colors)
      if frozen # version complétée (décision 01h49) : couleurs figées, à la place exacte de la lecture directe
        json[:theme] = json[:theme].merge(colors: frozen["theme_colors"])
        json[:colors] = frozen["tenant_colors"]
      end
      # Jumeau du Studio (mode design) : fichiers du BROUILLON (la fiche), appliqués avec la part brouillon ; « Voir la
      # version publiée » garde ceux de la version.
      json[:design_assets] = live_assets if preview&.design?
      json.merge(published)
    end

    def theme_asset_paths(tenant, versions)
      versions.to_h do |kind, version|
        [ kind.to_s, kiosk_theme_asset_path(tenant: tenant.public_id, kind: kind, v: version, preview_token: preview && preview_token,
                                            remote_token: Current.kiosk_remote && remote_token) ]
      end
    end
  end
end
