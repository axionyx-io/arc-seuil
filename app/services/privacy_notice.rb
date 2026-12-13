# frozen_string_literal: true

# Texte de confidentialité montré au visiteur (RGPD-03) : UN SEUL point de lecture pour l'invitation (bloc en installation
# interne), la tablette et la page publique (décision d'Axionyx du 02/12, carte d'intégration 23h40). Le texte en vigueur
# est celui de la partie « textes » PUBLIÉE du site (lot 3, point 18 de la V2 ; décision 23h40 (4)) : version de CE
# visiteur (`release: :visitor`, en-tête X-Seuil-Release), sinon version effective ; sans aucune version publiée
# (développement, entité neuve), lecture directe comme avant (G1). Site : celui donné (visite, tablette, lien ?site=),
# sinon le site principal de l'entité (son premier site). Langue demandée, sinon langue par défaut de l'entité.
# Seuls cet accesseur (par TextsPart), la validation du modèle et l'écran d'administration lisent privacy_text
# (spec/services/privacy_notice_spec.rb).
module PrivacyNotice
  module_function

  def published_text(tenant, locale = I18n.locale, site_tenant: nil, release: :visitor)
    site_tenant ||= tenant.site_tenants.order(:id).first
    return direct_text(tenant, locale) if site_tenant.nil?

    TextsPart.privacy(site_tenant, locale, release: release)
  end

  # Même texte en HTML (contenu riche, V2 point 15 : HtmlRenderer, classes seulement, assaini) ; nil si l'entité n'en a
  # pas rédigé. Seule source du v-html de la tablette (kiosk: true, liens rendus en texte) et de la page publique.
  def published_html(tenant, locale = I18n.locale, site_tenant: nil, release: :visitor, kiosk: false)
    site_tenant ||= tenant.site_tenants.order(:id).first
    if site_tenant.nil?
      document = direct_document(tenant, locale)
      values = { "tenant.name" => tenant.name }
      return kiosk ? RichText::Translations.kiosk_html(document, values: values) : RichText::Translations.html(document, values: values)
    end

    TextsPart.privacy_html(site_tenant, locale, release: release, kiosk: kiosk)
  end

  # Document présenté (e-mail : rendu et images jointes par le mailer), avec les valeurs de ses données ; [nil, {}] sinon.
  def published_document(tenant, locale = I18n.locale, site_tenant: nil, release: :visitor)
    site_tenant ||= tenant.site_tenants.order(:id).first
    return [ direct_document(tenant, locale), { "tenant.name" => tenant.name } ] if site_tenant.nil?

    [ TextsPart.privacy_document(site_tenant, locale, release: release), TextsPart.rich_values(site_tenant) ]
  end

  # Entité sans aucun site : rien n'a pu être publié, lecture directe (G1).
  def direct_text(tenant, locale)
    document = direct_document(tenant, locale)
    return nil unless document
    return TextsPart.privacy_texts(tenant)[direct_locale(tenant, locale)] if tenant.privacy_doc.blank?

    RichText::Translations.text(document, values: { "tenant.name" => tenant.name })
  end

  def direct_document(tenant, locale)
    shown = direct_locale(tenant, locale)
    shown && tenant.privacy_documents[shown]
  end

  def direct_locale(tenant, locale)
    documents = tenant.privacy_documents
    [ locale.to_s, tenant.default_locale ].find { |l| documents[l] }
  end
end
