# frozen_string_literal: true

module RichText
  # Textes par langue passés à l'éditeur riche (V2 point 15, reste : confidentialité, consignes de sécurité, textes du
  # site ; ADR-0030 §3.3) : un document SeuilDoc par langue, rangé À CÔTÉ de la colonne de texte d'origine.
  #
  # - Lecture : le document enregistré ; à défaut, le texte d'origine converti À LA LECTURE (MarkdownImporter.from_plain :
  #   un paragraphe par bloc, retours à la ligne gardés, aucun signe interprété). Aucune donnée n'est réécrite : un texte
  #   jamais réenregistré s'affiche exactement comme avant (spec/services/rich_text/translations_demo_spec.rb).
  # - Écriture (assign) : documents validés contre le profil et le contexte de variables ; la colonne d'origine reçoit le
  #   texte brut (TextRenderer, variables vides) pour la recherche, le retour arrière et les lecteurs anciens. Une langue
  #   vidée est absente (repli), comme pour les règlements (B1).
  # - Rendus : html (pages et kiosque : HtmlRenderer, classes seulement, assaini), email (EmailRenderer), text
  #   (TextRenderer) ; variables substituées au rendu, valeurs échappées.
  module Translations
    module_function

    def locales = Tenant::SUPPORTED_LOCALES

    # { "fr" => Document, … } : documents enregistrés, sinon textes convertis ; langues vides omises.
    def documents(docs, texts, profile:, context:)
      docs = normalize(docs)
      texts = normalize(texts)
      (docs.keys | texts.keys).filter_map do |locale|
        doc = document(docs[locale], texts[locale], profile: profile, context: context)
        [ locale, doc ] if doc && !doc.blank?
      end.to_h
    end

    # Le document d'une langue : enregistré, sinon converti depuis le texte ; nil si rien.
    def document(doc, text, profile:, context:)
      return Document.parse(doc, profile: profile, context: context) if doc.present?
      return nil if text.blank?

      # Aucune pastille : « {{…}} » écrit dans un texte d'avant restait du texte, il le reste (sans perte).
      MarkdownImporter.with_variables([]) { MarkdownImporter.plain_document(text, profile, context) }
    end

    # Documents soumis par l'éditeur → [documents (JSON par langue), textes bruts par langue]. Lève Document::Invalid.
    # `values` : données déjà connues à l'enregistrement (nom de l'entité, du site) écrites dans le texte brut ; une donnée
    # propre au passage (visiteur, hôte) y reste absente sans laisser de trou (Renderer, pi15-m2) : le texte SERVI est
    # toujours rendu depuis le document avec toutes ses données (TextsPart).
    def assign(input, profile:, context:, values: {})
      parsed = normalize(input).filter_map do |locale, doc|
        next if doc.blank?

        document = begin
          Document.parse(doc, profile: profile, context: context)
        rescue Document::Invalid => e
          raise e.with(locale: locale) # l'écran dit quelle langue (geste du 08/12 08h40)
        end
        [ locale, document ] unless document.blank?
      end.to_h
      [ parsed.transform_values(&:to_h), parsed.transform_values { |doc| TextRenderer.render(doc, values: values) } ]
    end

    def html(document, values: {})
      document && HtmlRenderer.render(document, values: values, assets: RichTextAsset.resolver)
    end

    # HTML servi à la TABLETTE (kiosque, jumeau du Studio) : liens rendus en texte, adresse entre parenthèses
    # (HtmlRenderer kiosk: true, décision d'Axionyx du 08/12 04h34). Seule voie pour tout HTML riche du kiosque.
    def kiosk_html(document, values: {})
      document && HtmlRenderer.render(document, values: values, assets: RichTextAsset.resolver, kiosk: true)
    end

    # E-mail, texte DANS une phrase (« … au lieu d'attente : X ») : le contenu des paragraphes du rendu d'e-mail (échappé
    # puis liste blanche), séparés par <br>. Profil court seulement (paragraphes) : aucun bloc dans une phrase.
    def email_inline(document, values: {})
      return nil unless document

      paragraphs = Nokogiri::HTML5.fragment(email(document, values: values).to_s).css("p").map(&:inner_html)
      paragraphs.join("<br>").html_safe # rubocop:disable Rails/OutputSafety -- sous-arbre du rendu d'e-mail déjà assaini
    end

    def text(document, values: {})
      document && TextRenderer.render(document, values: values)
    end

    def email(document, values: {})
      document && EmailRenderer.render(document, values: values, assets: RichTextAsset.resolver)
    end

    def normalize(value)
      hash = value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value
      (hash.is_a?(Hash) ? hash : {}).to_h.transform_keys(&:to_s).slice(*locales)
    end
  end
end
