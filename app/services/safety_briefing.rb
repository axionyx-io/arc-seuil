# frozen_string_literal: true

# Consignes de sécurité au kiosque (KIO-12) : l'écran « safety » du type montre un texte ou une vidéo courte, à chaque
# visite ou à la première seulement. « Première » se reconnaît au visiteur : un pré-annoncé par son jeton, un visiteur
# sans rendez-vous seulement sur correspondance forte (nom et e-mail, comme la dispense de signature) ; un visiteur
# inconnu les voit. Le serveur exige qu'elles aient été vues (jusqu'au bout pour une vidéo, côté tablette) quand elles
# sont dues, et garde l'heure sur le passage.
module SafetyBriefing
  module_function

  # Les consignes sont-elles dues pour ce visiteur (nil = inconnu) avec ce type ? skipped:, site_tenant: et on_path:
  # facultatifs : tous les appels (lots A, 3 et 14) restent valables. Sans site_tenant, le site de la borne de la requête
  # (Current.kiosk), sinon le site principal de l'entité (carte d'intégration d'Axionyx, 02/12 23h40). on_path : l'étape
  # « safety » est-elle sur le chemin rejoué (Journey::Replay) ; nil = quelque part dans le parcours PUBLIÉ de ce site
  # (Journey::Published), jamais la colonne flow (décision 00h38). Les consignes sont lues dans la version PUBLIÉE en
  # vigueur de ce site (part « texts »).
  def due?(visitor_type, visitor, skipped: [], site_tenant: nil, on_path: nil)
    site_tenant ||= default_site_tenant(visitor_type)
    return false unless content?(visitor_type, site_tenant, on_path: on_path) && !Array(skipped).include?("safety")
    return true if visitor_type.safety_frequency == "every"

    !seen?(visitor_type, visitor)
  end

  # L'écran est au parcours et a quelque chose à montrer (sans considérer le visiteur).
  # Étape sur le chemin (rejoué, sinon parcours publié du site) et texte ou vidéo PUBLIÉS pour ce site (part « texts »).
  def content?(visitor_type, site_tenant = nil, on_path: nil)
    site_tenant ||= default_site_tenant(visitor_type)
    on_path = Journey::Published.for(visitor_type, site_tenant: site_tenant).steps.include?("safety") if on_path.nil?
    on_path && Journey.safety_content?(visitor_type, site_tenant)
  end

  def seen?(visitor_type, visitor)
    return false unless visitor&.persisted?

    CheckIn.joins(:visit).where(visitor_id: visitor.id, visits: { visitor_type_id: visitor_type.id }).where.not(safety_viewed_at: nil).exists?
  end

  # Contenu servi à la tablette : texte brut dans la langue du visiteur (tablettes pas encore rechargées), le même en HTML
  # de notre rendu serveur assaini (V2 point 15 : seule source du v-html de l'écran), vidéo par son URL.
  def present(visitor_type, video_url:, site_tenant: nil)
    site_tenant ||= default_site_tenant(visitor_type)
    { text: TextsPart.safety_text(visitor_type, site_tenant), html: TextsPart.safety_html(visitor_type, site_tenant),
      video: TextsPart.safety_video(visitor_type, site_tenant) ? video_url : nil }
  end

  # Site de la borne qui sert la requête (même entité), sinon le site principal de l'entité (son premier site, comme
  # /visit/privacy). nil : entité sans site (TextsPart lit alors le brouillon, aucune publication n'étant possible).
  def default_site_tenant(visitor_type)
    site = Current.kiosk&.site
    (site && site.site_tenant_for(visitor_type.tenant)) || SiteTenant.where(tenant_id: visitor_type.tenant_id).order(:id).first
  end
end
