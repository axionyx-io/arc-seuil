# frozen_string_literal: true

# Part « texts » de la publication de la tablette (V2 points 15 et 18, contrat du jumeau et de la publication, décision G1 et
# décision d'Axionyx du 02/12 21h52) : ce que la tablette affiche comme texte n'atteint les visiteurs qu'à la
# publication. Enregistrer écrit le brouillon (tables d'origine) ; « Publier » (Studio, un seul bouton) en fige ici :
#
# - site : textes du site (accueil, fin, lieu d'attente, consignes, consigne de badge), par langue ;
# - privacy : texte de confidentialité de l'entité (RGPD-03), par langue ;
# - policies : version EN VIGUEUR de chaque règlement (identifiant public, numéro) ; une version publiée ne se modifie
#   plus sur place (Policy#frozen_content?) : la part n'a donc pas à copier son texte, et l'empreinte signée reste celle
#   de la ligne ;
# - safety : consignes de sécurité de chaque type de visiteur : texte par langue et vidéo (clé de stockage du fichier ;
#   une vidéo publiée n'est jamais purgée tant qu'une publication la cite, VisitorType) ;
# - entrances : lieu d'attente de chaque entrée du site (ADM-16), par langue ;
# - policy_kinds : types de règlement que le site présente.
#
# Ce qui est en vigueur pour les visiteurs = la version publiée, PARTOUT : tablette, poste d'accueil, lien de
# signature. Sans aucune version publiée (développement, entité neuve), lecture directe comme avant (G1).
module TextsPart
  module_function

  # Textes du site que la tablette affiche (accueil, au revoir, lieu d'attente, consignes, consigne de badge).
  SITE_TEXT_KEYS = %w[welcome farewell waiting_area instructions badge_instructions].freeze

  # --- Contrat KioskPublication ---------------------------------------------------------------------------------------

  # Contrat des parts (contrat du jumeau et de la publication §3, décision d'Axionyx du 02/12 23h03) :
  # - preview : LECTURE PURE du brouillon (Studio, tablette jumelle) ; aucune écriture ; pour un brouillon inchangé,
  #   exactement le JSON que freeze! rendrait ;
  # - freeze! : appelée seulement par KioskPublication.publish!, sous son verrou. La part texts ne crée rien à figer :
  #   règlements, textes et vidéo sont déjà des versions ou des fichiers cités par référence ; la version publiée d'un
  #   règlement est gelée par sa présence dans l'instantané (Policy#published?). Même JSON que preview.
  # - snapshot : ancien nom du socle e42afcf5, gardé pour la transition (= freeze!).
  def preview(site_tenant) = draft_json(site_tenant)
  def freeze!(site_tenant) = draft_json(site_tenant)
  def snapshot(site_tenant) = freeze!(site_tenant)

  # OBLIGATOIRE (contrat §3, sha 561d673c ; décisions Axionyx 01h28 et 01h49) : ce que la tablette SERT à cet instant pour
  # cette part, au format de freeze!, seule source d'une part « texts » complétée par KioskPublication.publish_initial!.
  # Version en service qui porte la part : cette part, telle quelle (jamais le brouillon). Sinon (version publiée avant que
  # la part soit branchée, ou aucune version) : la tablette lit les tables en direct (frozen → nil), c'est donc ce qu'elle
  # sert ; les complétions faites AVANT tout enregistrement de texte (SiteTenant#update_settings!, fiche de l'entité)
  # garantissent qu'un brouillon n'y arrive jamais. « Rien ne change à l'écran » : GET avant == GET après.
  def served_now(site_tenant)
    KioskPublication.release_for(site_tenant, requested: nil)&.part(:texts) || draft_json(site_tenant)
  end

  # Tout est RELU en base (entité, réglages, site) : un objet chargé avant une modification ne fige jamais l'état
  # d'avant (garde à l'exécution du 02/12 : la confidentialité restait l'ancienne avec une entité en mémoire).
  def draft_json(site_tenant)
    site_tenant = SiteTenant.includes(:tenant, :site).find(site_tenant.id)
    ActsAsTenant.with_tenant(site_tenant.tenant) do
      { "site" => site_tenant.site_settings.to_h["texts"].to_h,
        # Contenu riche (V2 point 15) : documents ENREGISTRÉS seulement (clé absente sinon : instantané inchangé).
        **site_doc_entry(site_tenant.site_settings.to_h["texts_doc"]),
        "privacy" => privacy_texts(site_tenant.tenant),
        # Contenu riche (V2 point 15) : seulement les documents ENREGISTRÉS ; un texte jamais réenregistré reste dans
        # « privacy » et se convertit à la lecture (une version publiée avant le point 15 se lit donc à l'identique).
        **rich_entry("privacy_doc", site_tenant.tenant.privacy_doc),
        "policies" => Policy.active.order(:kind, version: :desc).group_by(&:kind)
                            .transform_values { |list| { "id" => list.first.public_id, "version" => list.first.version } },
        "policy_kinds" => Array(site_tenant.site_settings.to_h["policy_kinds"]),
        # Entrées valides seulement (clé présente), comme Site#entrance_list (revue de 09c653d7, g1).
        "entrances" => site_tenant.site.entrance_list.to_h { |e| [ e["key"], e["waiting_area_i18n"].to_h.compact_blank ] },
        # Contenu riche (V2 point 15) : lieux d'attente ENREGISTRÉS en document seulement (clé absente sinon).
        **entrances_doc_entry(site_tenant.site.entrance_list),
        "safety" => VisitorType.ordered.includes(safety_video_attachment: :blob).to_h do |type|
          [ type.public_id, { "text" => safety_texts(type), "video" => type.safety_video.attached? ? type.safety_video.blob.key : nil,
                              **rich_entry("doc", type.safety_doc_i18n) } ]
        end }
    end
  end

  # Rien à fusionner dans /kiosk/state : chaque lecture passe par la part figée (méthodes ci-dessous), y compris celles
  # du serveur (signature, consignes, arrivée), pour que la tablette et la validation lisent la même version.
  def serve(_part, _site_tenant)
    {}
  end

  # Toujours publiable : un site qui présente un type de règlement sans version en vigueur n'en fait rien signer,
  # comme avant la V2 (les trois types sont présentés par défaut, même absents).
  def check(_site_tenant)
    []
  end

  # --- Lectures (version du visiteur, sinon brouillon direct) ---------------------------------------------------------

  # Part figée servie : `release` explicite (état de la tablette), sinon la version de CE visiteur (en-tête
  # X-Seuil-Release), sinon la version effective. nil : aucune version publiée.
  def frozen(site_tenant, release: :visitor)
    return nil if site_tenant.nil?
    # Aperçu du parcours (ADM-08, revue de b039526e t2) : l'administrateur prévisualise son BROUILLON avant de publier.
    return nil if Current.preview?

    release = KioskPublication.release_for(site_tenant) if release == :visitor
    release&.part(:texts)
  end

  # Textes du site, forme de SiteSettings#to_h["texts"] (clé → langue → texte).
  def site_texts(site_tenant, release: :visitor)
    part = frozen(site_tenant, release: release)
    part ? part["site"].to_h : site_tenant.site_settings.to_h["texts"].to_h
  end

  # Un texte du site dans une langue, avec le même repli que SiteSettings#text. Texte brut : celui d'origine tant qu'il
  # n'a pas de document, sinon le document rendu en texte. `values` : données du passage (visiteur, hôte) en plus de
  # l'entité et du site, pour les contextes qui les permettent (site_text.instructions…).
  def site_text(site_tenant, key, locale = I18n.locale, release: :visitor, values: {})
    docs, texts, shown = site_text_shown(site_tenant, key, locale, release: release)
    return nil unless shown
    return texts[shown] if docs[shown].blank?

    RichText::Translations.text(site_document_of(key, docs, texts, shown), values: rich_values(site_tenant).merge(values))
  end

  # Même texte en HTML (HtmlRenderer : classes seulement, assaini ; même rendu que l'aperçu de l'éditeur) ; nil si le site
  # n'en a pas. La tablette met en ligne le titre d'accueil, l'au revoir et le lieu d'attente (kiosk/lib/rich.ts).
  def site_text_html(site_tenant, key, locale = I18n.locale, release: :visitor, values: {})
    docs, texts, shown = site_text_shown(site_tenant, key, locale, release: release)
    shown && RichText::Translations.kiosk_html(site_document_of(key, docs, texts, shown), values: rich_values(site_tenant).merge(values))
  end

  # Texte du site DANS une phrase d'e-mail (avis de colis : « au lieu d'attente : X ») : rendu d'e-mail en ligne.
  def site_text_email_inline(site_tenant, key, locale = I18n.locale, release: :visitor)
    docs, texts, shown = site_text_shown(site_tenant, key, locale, release: release)
    shown && RichText::Translations.email_inline(site_document_of(key, docs, texts, shown), values: rich_values(site_tenant))
  end

  # Textes du site servis à la tablette dans les langues SAISIES (la tablette fait le repli, comme avant) : [texte brut,
  # HTML], chacun { clé => { langue => … } } ; texte brut rendu depuis le document avec les données de l'entité et du site
  # (pi15-m2), le texte d'avant tel quel sinon. Données d'un passage (visiteur, hôte) : à l'arrivée (ArrivalResponse).
  def site_texts_served(site_tenant, keys, release: :visitor)
    part = frozen(site_tenant, release: release)
    stored_docs = (part ? part["site_doc"] : site_tenant.site_settings.to_h["texts_doc"]).to_h
    stored_texts = site_texts(site_tenant, release: release)
    own = ->(key) { (RichText::Translations.normalize(stored_docs[key]).compact_blank.keys | stored_texts[key].to_h.compact_blank.keys) }
    plain = keys.to_h { |key| [ key, own.(key).to_h { |l| [ l, site_text(site_tenant, key, l, release: release) ] }.compact ] }
    html = keys.to_h { |key| [ key, own.(key).to_h { |l| [ l, site_text_html(site_tenant, key, l, release: release) ] }.compact ] }
    [ plain.compact_blank, html.compact_blank ]
  end

  # Lieu d'attente d'une arrivée : [texte brut, HTML, HTML d'e-mail en ligne] (même règle que waiting_area : celui de
  # l'entrée, sinon celui du site).
  def waiting_area_rendered(site_tenant, entrance_key, locale = I18n.locale, release: :visitor)
    document = entrance_waiting_document(site_tenant, entrance_key, locale, release: release)
    unless document
      return [ site_text(site_tenant, :waiting_area, locale, release: release), site_text_html(site_tenant, :waiting_area, locale, release: release),
               site_text_email_inline(site_tenant, :waiting_area, locale, release: release) ]
    end

    values = rich_values(site_tenant)
    [ RichText::Translations.text(document, values: values), RichText::Translations.kiosk_html(document, values: values),
      RichText::Translations.email_inline(document, values: values) ]
  end

  # Document du lieu d'attente propre à l'entrée (langue demandée, sinon français), ou nil.
  def entrance_waiting_document(site_tenant, entrance_key, locale, release:)
    part = frozen(site_tenant, release: release)
    entrance = if part
      { "waiting_area_i18n" => part["entrances"].to_h[entrance_key.to_s], "waiting_area_doc_i18n" => part["entrances_doc"].to_h[entrance_key.to_s] }
    else
      site_tenant.site.entrance(entrance_key).to_h
    end
    documents = Site.waiting_area_documents(entrance)
    documents[locale.to_s] || documents["fr"]
  end

  # [documents, textes, langue présentée] d'un texte du site : langue demandée, sinon langue par défaut de l'application.
  def site_text_shown(site_tenant, key, locale, release:)
    part = frozen(site_tenant, release: release)
    docs = RichText::Translations.normalize((part ? part["site_doc"] : site_tenant.site_settings.to_h["texts_doc"]).to_h[key.to_s])
    texts = site_texts(site_tenant, release: release)[key.to_s].to_h
    shown = [ locale.to_s, I18n.default_locale.to_s ].find { |l| docs[l].present? || texts[l].present? }
    [ docs, texts, shown ]
  end

  def site_document_of(key, docs, texts, locale)
    RichText::Translations.document(docs[locale], texts[locale], **SiteSettings.rich(key))
  end

  def entrances_doc_entry(entrances)
    docs = entrances.to_h { |e| [ e["key"], RichText::Translations.normalize(e["waiting_area_doc_i18n"]).compact_blank ] }.compact_blank
    docs.empty? ? {} : { "entrances_doc" => docs }
  end

  def site_doc_entry(texts_doc)
    docs = texts_doc.to_h.transform_values { |by_locale| RichText::Translations.normalize(by_locale).compact_blank }.compact_blank
    docs.empty? ? {} : { "site_doc" => docs }
  end

  # Confidentialité par langue (forme Tenant#privacy_text).
  def privacy_by_locale(site_tenant, release: :visitor)
    part = frozen(site_tenant, release: release)
    part ? part["privacy"].to_h : privacy_texts(site_tenant.tenant)
  end

  # Texte de confidentialité dans une langue, avec le repli de Tenant#privacy (langue par défaut de l'entité). Texte
  # brut : celui d'origine tant qu'il n'a pas de document, sinon le document rendu en texte (variables remplacées).
  def privacy(site_tenant, locale = I18n.locale, release: :visitor)
    docs, texts, shown = privacy_shown(site_tenant, locale, release: release)
    return nil unless shown
    return texts[shown] if docs[shown].blank?

    RichText::Translations.text(privacy_document_of(docs, texts, shown), values: rich_values(site_tenant))
  end

  # Même texte en HTML (HtmlRenderer : classes seulement, assaini) ; nil si l'entité n'en a pas rédigé.
  # kiosk: true → liens rendus en texte (tablette, RichText::Translations.kiosk_html) ; la page publique garde le lien.
  def privacy_html(site_tenant, locale = I18n.locale, release: :visitor, kiosk: false)
    docs, texts, shown = privacy_shown(site_tenant, locale, release: release)
    return nil unless shown

    document = privacy_document_of(docs, texts, shown)
    kiosk ? RichText::Translations.kiosk_html(document, values: rich_values(site_tenant)) : RichText::Translations.html(document, values: rich_values(site_tenant))
  end

  # Document présenté (e-mail : rendu par le mailer, images jointes) ; nil si aucun texte.
  def privacy_document(site_tenant, locale = I18n.locale, release: :visitor)
    docs, texts, shown = privacy_shown(site_tenant, locale, release: release)
    shown && privacy_document_of(docs, texts, shown)
  end

  # [documents, textes, langue présentée] : langue demandée si elle a un texte, sinon langue par défaut de l'entité.
  def privacy_shown(site_tenant, locale, release:)
    part = frozen(site_tenant, release: release)
    tenant = site_tenant.tenant
    docs = RichText::Translations.normalize(part ? part["privacy_doc"] : tenant.privacy_doc)
    texts = part ? part["privacy"].to_h : privacy_texts(tenant)
    shown = [ locale.to_s, tenant.default_locale ].find { |l| docs[l].present? || texts[l].present? }
    [ docs, texts, shown ]
  end

  def privacy_document_of(docs, texts, locale)
    RichText::Translations.document(docs[locale], texts[locale], **Tenant::PRIVACY_RICH)
  end

  # Données d'un texte du site ou de l'entité (contextes privacy, safety, site_text.*) connues hors d'une visite.
  def rich_values(site_tenant)
    { "tenant.name" => site_tenant.tenant.name, "site.name" => site_tenant.site.name }
  end

  # Clé de la part pour des documents ENREGISTRÉS seulement : absente tant qu'aucun n'existe (instantané inchangé).
  def rich_entry(key, docs)
    docs = RichText::Translations.normalize(docs).compact_blank
    docs.empty? ? {} : { key => docs }
  end

  # Règlements en vigueur pour les visiteurs : versions publiées ; sans aucune publication, versions actives (G1).
  def policies(site_tenant, release: :visitor)
    part = frozen(site_tenant, release: release)
    return Policy.active unless part

    ids = part["policies"].to_h.values.map { |entry| entry["id"] }
    Policy.where(public_id: ids)
  end

  # Consignes de sécurité d'un type dans une langue (repli : langue par défaut de l'application), publiées sinon
  # directes. Un type né après la publication n'a pas de consigne publiée : rien n'est montré avant publication.
  # Texte brut : celui d'origine tant qu'il n'a pas de document, sinon le document rendu en texte (V2 point 15).
  def safety_text(visitor_type, site_tenant, locale = I18n.locale, release: :visitor)
    docs, texts, shown = safety_shown(visitor_type, site_tenant, locale, release: release)
    return nil unless shown
    return texts[shown] if docs[shown].blank?

    RichText::Translations.text(safety_document_of(docs, texts, shown), values: site_tenant ? rich_values(site_tenant) : {})
  end

  # Mêmes consignes en HTML (HtmlRenderer : classes seulement, assaini) ; nil si le type n'en a pas.
  def safety_html(visitor_type, site_tenant, locale = I18n.locale, release: :visitor)
    docs, texts, shown = safety_shown(visitor_type, site_tenant, locale, release: release)
    shown && RichText::Translations.kiosk_html(safety_document_of(docs, texts, shown), values: site_tenant ? rich_values(site_tenant) : {})
  end

  # [documents, textes, langue présentée] : langue demandée si elle a un texte, sinon langue par défaut de l'application.
  def safety_shown(visitor_type, site_tenant, locale, release:)
    part = frozen(site_tenant, release: release)
    entry = part && part["safety"].to_h[visitor_type.public_id].to_h
    docs = RichText::Translations.normalize(entry ? entry["doc"] : visitor_type.safety_doc_i18n)
    texts = entry ? entry["text"].to_h : safety_texts(visitor_type)
    shown = [ locale.to_s, I18n.default_locale.to_s ].find { |l| docs[l].present? || texts[l].present? }
    [ docs, texts, shown ]
  end

  def safety_document_of(docs, texts, locale)
    RichText::Translations.document(docs[locale], texts[locale], **VisitorType::SAFETY_RICH)
  end

  # Vidéo de sécurité publiée d'un type (blob), sinon la vidéo directe ; nil : aucune.
  def safety_video(visitor_type, site_tenant, release: :visitor)
    part = frozen(site_tenant, release: release)
    return (visitor_type.safety_video.attached? ? visitor_type.safety_video.blob : nil) unless part

    key = part["safety"].to_h[visitor_type.public_id].to_h["video"]
    key && ActiveStorage::Blob.find_by(key: key)
  end

  # Vidéo d'un type par son identifiant public, d'après la version publiée, même si le type a été supprimé depuis
  # (arbitrage (a) d'Axionyx, 03/12 : supprimer un type est un brouillon ; un parcours ouvert ne reçoit jamais un 404).
  # Sans aucune publication : le type courant.
  def safety_video_for(type_public_id, site_tenant, release: :visitor)
    part = frozen(site_tenant, release: release)
    unless part
      type = VisitorType.find_by(public_id: type_public_id.to_s)
      return type&.safety_video&.attached? ? type.safety_video.blob : nil
    end
    key = part["safety"].to_h[type_public_id.to_s].to_h["video"]
    key && ActiveStorage::Blob.find_by(key: key)
  end

  # Clé de vidéo citée par une publication non annulée (la vidéo ne doit pas être purgée).
  def video_published?(blob)
    return false if blob.nil?

    KioskRelease.where.not(state: "cancelled")
                .where("JSON_SEARCH(snapshot, 'one', ?, NULL, '$.parts.texts.safety.*.video') IS NOT NULL", blob.key).exists?
  end

  # Lieu d'attente d'une arrivée (ADM-16, même règle que CheckIn#waiting_area) : celui de l'entrée, sinon du site.
  def waiting_area(site_tenant, entrance_key, locale = I18n.locale, release: :visitor)
    waiting_area_rendered(site_tenant, entrance_key, locale, release: release).first
  end

  # Types de règlement que le site présente.
  def policy_kinds(site_tenant, release: :visitor)
    part = frozen(site_tenant, release: release)
    part ? Array(part["policy_kinds"]) : Array(site_tenant.site_settings.to_h["policy_kinds"])
  end

  def privacy_texts(tenant)
    (tenant.privacy_text.is_a?(Hash) ? tenant.privacy_text : {}).to_h.transform_keys(&:to_s)
                                                                  .slice(*Tenant::SUPPORTED_LOCALES).compact_blank
  end

  def safety_texts(type)
    (type.safety_text_i18n.is_a?(Hash) ? type.safety_text_i18n : {}).to_h.transform_keys(&:to_s)
                                                                       .slice(*Tenant::SUPPORTED_LOCALES).compact_blank
  end
end
