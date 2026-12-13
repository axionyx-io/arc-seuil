# frozen_string_literal: true

module Guest
  # Texte de confidentialité d'une entité (RGPD-03, devoir d'information nLPD/RGPD ; contrôle qualité du 28/11) : page
  # PUBLIQUE, sans jeton ni donnée personnelle, que l'invitation du visiteur pré-annoncé cite (guest_privacy_url). Adressée
  # par l'identifiant public UUID de l'entité (jamais l'id ni le slug) ; une entité inconnue ou inactive : 404 qui ne dit
  # rien. FR, DE ou EN par ?locale= ; texte de l'entité dans cette langue, sinon dans sa langue par défaut, sinon le texte
  # par défaut. Ni session, ni cache, ni indexation ; débit limité avec les autres pages /visit/ (Rack::Attack).
  class PrivacyController < ApplicationController
    layout "guest"

    def show
      request.session_options[:skip] = true # page publique : aucun cookie de session
      response.headers["Cache-Control"] = "no-store"
      response.headers["Referrer-Policy"] = "no-referrer"
      response.headers["X-Robots-Tag"] = "noindex, nofollow"
      @tenant = Tenant.active.find_by!(public_id: params[:id].to_s)
      # Installation interne (V2, Q7) : aucune page publique ; 404 qui ne dit rien, comme une entité inconnue.
      raise ActiveRecord::RecordNotFound unless @tenant.external_links?
      # Version PUBLIÉE (décisions d'Axionyx du 02/12 22h09 et 23h27, g2) : celle du site que le lien désigne (?site=,
      # invitation), sinon du site principal de l'entité (son premier site). Ce site n'a jamais publié (ou l'entité n'a
      # aucun site) : le texte par défaut du produit, JAMAIS un brouillon. Site inconnu ou d'une autre entité : 404.
      # Lecture par l'accesseur unique PrivacyNotice (décision 23h40 (4)).
      site_tenant = privacy_site_tenant
      @site_param = params[:site].presence && site_tenant.site.public_id
      release = site_tenant && KioskPublication.release_for(site_tenant, requested: nil)
      text = release && PrivacyNotice.published_text(@tenant, I18n.locale, site_tenant: site_tenant, release: release)
      @text = text.presence || t("guest.privacy.default", tenant: @tenant.name)
      # Contenu riche (V2 point 15) : HTML de NOTRE rendu serveur (HtmlRenderer, classes, assaini) ; texte par défaut sinon.
      @html = text.presence && PrivacyNotice.published_html(@tenant, I18n.locale, site_tenant: site_tenant, release: release)
    end

    private

    def privacy_site_tenant
      scope = @tenant.site_tenants.includes(:site)
      return scope.order(:id).first if params[:site].blank?

      scope.joins(:site).find_by!(sites: { public_id: params[:site].to_s })
    end
  end
end
