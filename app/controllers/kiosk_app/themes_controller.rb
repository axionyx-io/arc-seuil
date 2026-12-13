# frozen_string_literal: true

module KioskApp
  # Thème du kiosque pour l'entité choisie (ADM-06, KIO-01) : couleurs, textes d'accueil et de fin par
  # langue, logo et fond. L'entité doit être rattachée au site de la tablette (KioskApp::SiteScope) ;
  # sinon 404 neutre.
  class ThemesController < BaseController
    include ThemeAssetSending

    allow_preview :show, :asset
    allow_remote :show, :asset # KIO-14
    # Logo et fond : non personnels, mis en cache (ThemeAssetSending).
    skip_before_action :no_store, only: :asset

    def show
      site_tenant = find_site_tenant
      theme = site_tenant.theme
      # En aperçu, l'URL du fichier porte le jeton (une balise <img> n'envoie pas d'en-tête).
      assets = theme[:assets].to_h do |kind, version|
        [ kind, kiosk_theme_asset_path(tenant: site_tenant.tenant.public_id, kind: kind, v: version, preview_token: preview && preview_token,
remote_token: Current.kiosk_remote && remote_token) ]
      end
      # Textes d'accueil et de fin publiés (part « texts »), comme /kiosk/state : texte brut et HTML (V2 point 15).
      texts, texts_html = TextsPart.site_texts_served(site_tenant, %w[welcome farewell])
      render json: { tenant: site_tenant.tenant.public_id, colors: theme[:colors], texts: texts, texts_html: texts_html, assets: assets }
    end

    def asset
      send_theme_asset(find_site_tenant, params[:kind].to_s, version: params[:v].presence)
    end

    private

    def preview_token
      super || params[:preview_token].presence
    end

    # Téléphone (KIO-14) : la balise <img>/<video> ne porte pas d'en-tête ; le jeton suit dans l'adresse.
    def remote_token
      super || params[:remote_token].presence
    end

    def find_site_tenant
      tenant = kiosk_tenant_for(params[:tenant]) or raise ActiveRecord::RecordNotFound
      current_site.site_tenants.find_by!(tenant_id: tenant.id)
    end
  end
end
