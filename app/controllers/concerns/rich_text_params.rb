# frozen_string_literal: true

# Textes par langue en contenu riche envoyés par RichTranslationsField (V2 point 15, reste : confidentialité, consignes de
# sécurité, textes du site) : { langue: SeuilDoc } en JSON dans la requête. Taille bornée AVANT toute analyse ; le
# document lui-même est jugé par RichText::Document.parse (profil et contexte du champ). Refus : 422 en clair, comme
# l'écran des règlements.
module RichTextParams
  extend ActiveSupport::Concern

  included do
    rescue_from RichText::Document::Invalid, with: :rich_error
  end

  private

  # Documents par langue au chemin donné (params.dig), ou nil si le champ n'est pas envoyé.
  def rich_docs_param(*path)
    raw = path.reduce(params) { |node, key| node.respond_to?(:key?) ? node[key] : nil } # valeur scalaire : aucun document
    return nil if raw.nil?

    hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw
    raise RichText::Document::Invalid, [ "rich_text.not_a_document" ] unless hash.is_a?(Hash)
    raise RichText::Document::Invalid, [ "rich_text.too_large" ] if hash.to_json.bytesize > RichText::Schema.limits.fetch("json_bytes") * Tenant::SUPPORTED_LOCALES.size

    JSON.parse(hash.to_json).slice(*Tenant::SUPPORTED_LOCALES) # arbre JSON pur (clés chaînes), sans Parameters
  end

  # Refus nommé quand on sait où (geste du 08/12 08h40, tranché par Axionyx à 08h43) : « fields » porte le champ, la langue,
  # la longueur et la limite, pour que l'écran affiche l'erreur À CÔTÉ du champ ; « details » le dit en clair.
  def rich_error(error)
    info = error.info.to_h.stringify_keys
    details = error.errors.map do |key|
      code = key.split(":").first.delete_prefix("rich_text.")
      next too_long_detail(info) if code == "too_long" && info["count"] && info["locale"]

      t("app.admin.rich_text_errors.#{code}", default: key)
    end
    fields = info["field"] ? [ info.slice("field", "locale", "code", "count", "max") ] : nil
    render json: { error: "invalid", details: details, fields: fields }.compact, status: :unprocessable_content
  end

  def too_long_detail(info)
    t("app.admin.rich_text_errors.too_long_counted", locale_code: info["locale"].upcase,
                                                     count: ActiveSupport::NumberHelper.number_to_delimited(info["count"], locale: I18n.locale),
                                                     max: ActiveSupport::NumberHelper.number_to_delimited(info["max"], locale: I18n.locale))
  end
end
