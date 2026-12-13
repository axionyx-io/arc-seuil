# frozen_string_literal: true

# Recherche par nom sur des champs chiffrés : name_normalized est chiffré de façon déterministe
# (égalité stricte possible en SQL), les recherches approchantes se font en mémoire sur de petits
# ensembles (visiteurs attendus du jour, liste de surveillance) — ADR-0005. Les modèles qui ont aussi
# last_name_normalized / company_normalized (carnet VIS-10) les remplissent de la même façon.
module SearchableByName
  extend ActiveSupport::Concern

  included do
    encrypts :name_normalized, deterministic: true, downcase: true
    before_validation :assign_name_normalized
    validate :last_name_has_letter
  end

  CJK = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/

  class_methods do
    # U+0000–U+024F : translittéré EXACTEMENT comme avant (même valeur, donc les noms déjà enregistrés se retrouvent).
    # Au-delà : forme de compatibilité d'abord (NFKC : « Ｗａｎｇ » pleine chasse = « Wang », « ﾀﾅｶ » demi-chasse =
    # « タナカ ») ; latin étendu sans translittération (« Ỷ ») : lettre de base ; toute autre lettre (grec, cyrillique, arabe,
    # chinois, japonais, devanagari…) GARDÉE en minuscule pliée (ς → σ), au lieu de devenir « ? » puis rien (nom normalisé
    # vide : recherche, liste de surveillance et reprise de fiche aveugles, lot du 11/12). Accents retirés seulement en
    # grec (tonos, dialytika) : ailleurs une marque distingue deux lettres (ガ ≠ カ, й ≠ и, voyelles du devanagari).
    # Saisie composée ou décomposée : même clé (NFC). Entre deux idéogrammes ou syllabes CJK, l'espace est retiré
    # (« 王 伟 » = « 王伟 »).
    def normalize_name(*parts)
      parts.compact.join(" ").unicode_normalize(:nfc).each_char.map { |char| normalize_char(char) }.join.unicode_normalize(:nfc)
           .gsub(/[^\p{L}\p{M}\p{N}]+/, " ").squish.gsub(/(?<=#{CJK}) (?=#{CJK})/o, "")
    end

    def normalize_char(char)
      # Tout caractère que l'ancienne règle translittérait : exactement comme avant ; celui qu'elle effaçait (« ? ») :
      # sa lettre de base, s'il en a une.
      return latin_char(char) if char.ord <= 0x24F
      return "" if char.match?(/[\u0300-\u036f]/) # marque isolée héritée d'une saisie latine : retirée comme avant

      compatible = char.unicode_normalize(:nfkc)
      return compatible.each_char.map { |part| normalize_char(part) }.join if compatible != char

      return latin_char(char) if char.match?(/\p{Latin}/)

      char = char.unicode_normalize(:nfd).gsub(/\p{Mn}/, "") if char.match?(/\p{Greek}/)
      char = "е" if char.match?(/[ёЁ]/) # ё s'écrit souvent е ; й reste distinct de и
      char.downcase(:fold)
    end

    # Latin : translittéré ; sinon la lettre de base sans ses marques (« Ỷ » → « y », « ễ » → « e ») ; sinon rien.
    def latin_char(char)
      latin = I18n.transliterate(char)
      return latin.downcase if latin != "?" || char == "?"

      base = char.unicode_normalize(:nfkd).gsub(/\p{M}/, "")
      base = I18n.transliterate(base) unless base.empty?
      base.include?("?") ? "" : base.downcase
    end

    # Égalité stricte sur le nom normalisé (SEC-02 « correspondance stricte »). Un nom sans lettre ni chiffre ne
    # correspond à RIEN (jamais « toutes les fiches au nom vide », lot du 11/12).
    def with_name(*parts)
      normalized = normalize_name(*parts)
      normalized.empty? ? none : where(name_normalized: normalized)
    end
  end

  # Un nom de famille saisi doit garder au moins une lettre ou un chiffre une fois normalisé : sinon la fiche serait
  # introuvable, jamais rapprochée et jamais contrôlée contre la liste de surveillance. Une fiche anonymisée (« — »,
  # enregistrée sans validation) n'est pas concernée.
  def last_name_has_letter
    return if last_name.blank? || (has_attribute?(:anonymized_at) && anonymized_at.present?)

    errors.add(:last_name, :invalid) if self.class.normalize_name(last_name).empty?
  end

  def assign_name_normalized
    self.name_normalized = self.class.normalize_name(last_name, first_name)
    self.last_name_normalized = self.class.normalize_name(last_name).presence if has_attribute?(:last_name_normalized)
    self.company_normalized = self.class.normalize_name(company).presence if has_attribute?(:company_normalized)
  end
end
