# frozen_string_literal: true

# Configuration servie au kiosque pour une entité sur un site (KIO-01, ADM-03 à 06) : thème, textes du site
# (lieu d'attente, consignes), types de visiteurs et champs visibles de leur formulaire. Rien de personnel :
# la tablette la reçoit avant toute saisie. Lue sous la portée de l'entité (KioskApp::SiteScope).
class KioskConfiguration
  # `release` : version publiée servie (point 18) ; :visitor = celle de ce visiteur (en-tête X-Seuil-Release).
  def initialize(site_tenant, only_type: nil, release: :visitor)
    @site_tenant = site_tenant
    @only_type = only_type
    @release = release
  end

  def as_json(*)
    settings = @site_tenant.site_settings
    # Textes publiés (part « texts », V2 points 15 et 18) : enregistrer un texte ne change rien avant « Publier ».
    # Contenu riche (V2 point 15) : texte brut rendu depuis le document (tablettes pas encore rechargées) et HTML de notre
    # rendu serveur assaini (*_html, seule source du v-html), par langue de l'entité.
    theme_texts, theme_html = TextsPart.site_texts_served(@site_tenant, %w[welcome farewell], release: @release)
    site_texts, site_html = TextsPart.site_texts_served(@site_tenant, %w[waiting_area instructions badge_instructions], release: @release)
    {
      theme: @site_tenant.theme.except(:assets).merge(texts: theme_texts, texts_html: theme_html),
      site_texts: site_texts.slice("waiting_area", "instructions"), site_texts_html: site_html,
      expected_only: settings.expected_only,
      visitor_types: visitor_types
    }
  end

  # Type d'une visite annoncée qui n'est pas à l'accueil (retiré, ou pas encore publié) : la tablette en a besoin pour
  # jouer son parcours. nil s'il est déjà dans la liste servie.
  def unlisted_type(type)
    ActsAsTenant.with_tenant(@site_tenant.tenant) do
      next if Journey::Listing.listed?(type, @site_tenant)

      type_json(Journey::Listing.live(type))
    end
  end

  private

  # Configuration = version EFFECTIVE, jamais celle que la tablette annonce (X-Seuil-Release, envoyé avec toutes ses
  # requêtes) : sinon elle rechargerait l'ancienne pendant PREVIOUS_GRACE.
  def visitor_types
    Current.set(kiosk_release: nil) do
      ActsAsTenant.with_tenant(@site_tenant.tenant) do
        items = @only_type ? [ Journey::Listing.live(@only_type) ] : Journey::Listing.items(@site_tenant)
        # Parcours servis de tous les types en une lecture (E6, premier affichage) : égaux à Published.for type par type.
        published = Journey::Published.for_many(items.map(&:type), site_tenant: @site_tenant)
        items.map { |item| type_json(item, published[item.type.id]) }
      end
    end
  end

  def type_json(item, published = nil)
    type = item.type
    # Parcours servi (V2-14, E5) : même source que le serveur pour juger l'arrivée (Journey::Published, jamais le brouillon).
    # `flow` et `flow_rules` restent servis aux tablettes d'avant la V2 jusqu'à leur rechargement, mais TIRÉS du parcours
    # publié (étapes, sans règle), jamais des colonnes.
    published ||= Journey::Published.for(type, site_tenant: @site_tenant)
    { public_id: type.public_id, key: type.key, name_i18n: item.name_i18n, flow: published.steps, group_visit: type.group_visit,
      send_wifi: type.send_wifi, # NOT-07 : accès Wi-Fi par SMS
      # Cases SMS de l'arrivée sans rendez-vous, règle unique SmsConsentOffer (accord par usage, décision 21h33) : accès
      # Wi-Fi de cette visite ; rappels des visites suivantes (accord durable, case à part).
      sms_wifi_offered: SmsConsentOffer.wifi?(visitor_type: type, site_tenant: @site_tenant),
      sms_reminders_offered: SmsConsentOffer.reminders?(visitor_type: type),
      flow_rules: [],
      journey: published.document,
      fields: type.form_fields.reject(&:hidden?).map do |field|
        { key: field.key, kind: field.kind, required: field.required?, standard: field.standard?,
          label_i18n: field.label_i18n, options: Array(field.options).map { |o| o.slice("value", "label_i18n") } }
      end }
  end
end
