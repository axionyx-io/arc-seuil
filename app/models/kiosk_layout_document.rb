# frozen_string_literal: true

# Document de mise en page de la tablette (V2-17, ADR-0031) : SCHÉMA FERMÉ, validé côté serveur à chaque enregistrement
# et avant toute publication. Zones et gabarits plutôt que placement libre au pixel (décision M15, à confirmer par Axionyx
# sur maquette) : c'est ce qui garantit paysage ET portrait, le clavier virtuel, le zoom et l'ordre de lecture.
#
#   { "schema" => 1,
#     "theme" => { "primary" => "#1f4e79", "primary_light" => nil | "#rrggbb", "primary_dark" => nil | "#rrggbb", "surface" => "#ffffff", "ink" => "#1b1f24",
#                  "radius" => "m", "font_scale" => "m", "background" => "color" | "image" },
#     "blocks" => [ { "id" => "logo", "kind" => "logo", "props" => { "align" => "start", "size" => "m" },
#                     "text" => { "fr" => "…", "de" => "…", "en" => "…" } } ],
#     "orientations" => { "landscape" => { "template" => "split", "zones" => { "aside" => [ids], "main" => [ids],
#                                                                              "footer" => [ids] } },
#                         "portrait" => { … } } }
#
# Garde-fous du serveur (le rendu réel est en plus MESURÉ côté éditeur, lib kiosk/design/guards.ts) : blocs connus,
# actions d'arrivée et de départ, choix de la langue et lien de confidentialité présents dans les DEUX orientations,
# plafonds par zone, textes bornés, couleurs lisibles (AA 4,5:1), fichiers du thème seulement. Une adresse web n'est plus
# refusée (V2 point 15, partage du bloc « Texte » riche décidé par Axionyx le 08/12 06h47) : tout HTML riche de la
# tablette passe par RichText::Translations.kiosk_html, qui rend un lien en texte suivi de son adresse.
#
# Bloc « Texte » riche : « doc » => { langue => SeuilDoc } (profil « layout », contexte « layout_text »), à côté de
# « text » (texte brut, réécrit depuis le doc à l'enregistrement : KioskLayout#sync_texts_from_docs). Un bloc d'avant,
# sans doc, se lit converti (text_documents), jamais réécrit.
# Problèmes rendus en codes stables (« missing_required:landscape:actions ») : l'écran les traduit.
class KioskLayoutDocument
  SCHEMA = 1
  KINDS = %w[logo title text image actions language privacy_link site_name clock spacer].freeze
  REQUIRED = %w[actions language privacy_link].freeze
  # Blocs uniques (un seul de chaque) : la tablette n'a qu'un jeu d'actions, un choix de langue, un lien, un nom.
  SINGLE = %w[logo actions language privacy_link site_name clock].freeze
  TEXT_KINDS = %w[title text].freeze
  LOCALES = %w[fr de en].freeze
  # Mêmes zones pour les 4 gabarits (DECISIONS Axionyx 03h36, maquette coquille 4659ccb2 qui fait foi) : « aside » est la
  # colonne (colonne + carte, plein écran), le bandeau (empilé) ou l'en-tête centré (centré) ; seul le rendu change.
  ZONES = %w[aside main footer].freeze
  TEMPLATES = %w[split stack centered full_bleed].index_with { ZONES }.freeze
  ZONE_MAX = { "aside" => 4, "main" => 8, "footer" => 3 }.freeze
  BLOCKS_MAX = 16
  TEXT_MAX = { "title" => 80, "text" => 280 }.freeze
  PROPS = {
    "align" => %w[start center end],
    "size" => %w[s m l],
    "emphasis" => %w[normal strong],
    "asset" => %w[logo background]
  }.freeze
  THEME_CHOICES = { "radius" => %w[none s m l], "font_scale" => %w[s m l], "background" => %w[color image] }.freeze
  # Clés admises à chaque niveau : toute autre clé est refusée (schéma fermé, rien d'inconnu n'atteint la tablette).
  KEYS = {
    "document" => %w[schema theme blocks orientations],
    "theme" => %w[primary primary_light primary_dark surface ink radius font_scale background],
    "block" => %w[id kind props text doc],
    "layout" => %w[template zones]
  }.freeze
  ID = /\A[a-z0-9_-]{1,32}\z/
  RICH_TEXT = { profile: :layout, context: "layout_text" }.freeze

  attr_reader :document

  def initialize(document)
    @document = document.is_a?(Hash) ? document : {}
  end

  # Clés en chaînes, ordre stable (l'empreinte d'une version publiée ne dépend pas de l'ordre d'écriture).
  def self.normalize(document)
    KioskRelease.canonical(document.deep_stringify_keys)
  end

  # Version n°1 tirée du thème actuel (couleurs, logo, fond, textes d'accueil) : la tablette d'avant, sans perte.
  def self.from_theme(site_tenant)
    # Clés en chaînes ou en symboles selon la source (réglages JSON du site, couleurs de l'entité) : lues sans distinction.
    theme = site_tenant.theme.deep_stringify_keys
    colors = theme["colors"] || {}
    texts = theme["texts"] || {}
    welcome = LOCALES.to_h { |l| [ l, texts.dig("welcome", l).to_s.first(TEXT_MAX["title"]) ] }.compact_blank
    build(primary: colors["primary"].presence || SiteTenant::DEFAULT_PRIMARY, welcome: welcome,
          background: theme.dig("assets", "background") ? "image" : "color")
  end

  # Document de départ, celui de la maquette (baseModel) : logo, titre et langues dans la colonne / le bandeau, carte
  # d'actions dans la scène, nom du site et confidentialité au pied ; « colonne + carte » en paysage, « empilé » (bandeau
  # de marque, comme l'accueil d'aujourd'hui) en portrait.
  def self.build(primary: SiteTenant::DEFAULT_PRIMARY, welcome: {}, background: "color")
    blocks = [
      { "id" => "logo", "kind" => "logo", "props" => { "align" => "center", "size" => "m" } },
      { "id" => "title", "kind" => "title", "props" => { "align" => "center", "size" => "m" }, "text" => welcome },
      { "id" => "language", "kind" => "language", "props" => { "align" => "center" } },
      { "id" => "actions", "kind" => "actions", "props" => { "size" => "l" } },
      { "id" => "site_name", "kind" => "site_name", "props" => { "align" => "center" } },
      { "id" => "privacy", "kind" => "privacy_link", "props" => { "align" => "center" } }
    ]
    zones = { "aside" => %w[logo title language], "main" => %w[actions], "footer" => %w[site_name privacy] }
    normalize(
      "schema" => SCHEMA,
      "theme" => { "primary" => primary, "surface" => "#ffffff", "ink" => "#1b1f24", "radius" => "m", "font_scale" => "m",
                   "background" => background },
      "blocks" => blocks,
      "orientations" => {
        "landscape" => { "template" => "split", "zones" => zones },
        "portrait" => { "template" => "stack", "zones" => zones }
      }
    )
  end

  # Mises en page enregistrées AVANT F (moteur de gabarits, geste a68c09ef du 07/12, F-2) : le document de départ de G
  # mettait tout dans la zone principale en portrait (et le titre dans la scène en paysage) ; rendu par les gabarits de F,
  # Empilé n'avait pas de bandeau, Colonne et Plein écran une colonne vide, et Plein écran paysage masquait les langues.
  # Un document dont les zones sont EXACTEMENT celles de G (aucun geste de mise en page n'existait avant F) reprend celles
  # de F et les réglages de blocs de F ; textes, thème, gabarits choisis et blocs ajoutés sont gardés. Tout autre document
  # est rendu tel quel. Lecture pure : appliqué au brouillon lu et à la version servie, jamais écrit en base.
  # Zones de départ de G, l'une ou l'autre selon l'orientation ou le gabarit d'alors (pile du geste : « Annexe essai 2 »
  # porte la première dans les deux orientations).
  LEGACY_ZONINGS = [
    { "main" => %w[logo site_name title actions language], "footer" => %w[privacy] },
    { "aside" => %w[logo site_name language], "main" => %w[title actions], "footer" => %w[privacy] }
  ].freeze

  def self.upgrade_legacy(document)
    return document unless legacy?(document)

    fresh = build
    props = fresh["blocks"].to_h { |b| [ b["id"], b["props"] ] }
    upgraded = document.deep_dup
    upgraded["blocks"] = upgraded["blocks"].map { |b| props.key?(b["id"]) ? b.merge("props" => props[b["id"]]) : b }
    upgraded["orientations"].each_key { |name| upgraded["orientations"][name]["zones"] = fresh["orientations"][name]["zones"] }
    normalize(upgraded)
  end

  def self.legacy?(document)
    orientations = document.is_a?(Hash) && document["orientations"]
    return false unless orientations.is_a?(Hash) && orientations.keys.sort == %w[landscape portrait]

    orientations.each_value.all? do |layout|
      zones = layout.is_a?(Hash) && layout["zones"]
      zones.is_a?(Hash) && LEGACY_ZONINGS.include?(zones.reject { |_, ids| ids.blank? })
    end
  end

  def valid? = problems.empty?

  # Couleurs que la tablette utilise : la couleur de marque telle quelle (bandeau, colonne, texte posé dessus), et pour
  # le bouton sur la carte claire et le thème sombre, le choix de l'admin ou la variante calculée.
  def primary_light
    theme = document["theme"] || {}
    theme["primary_light"] || computed_variant(theme, :light)
  end

  def primary_dark
    theme = document["theme"] || {}
    theme["primary_dark"] || computed_variant(theme, :dark)
  end

  def problems
    return [ "schema" ] unless document["schema"] == SCHEMA
    return [ "keys:document" ] unless closed?(document, "document")

    list = []
    blocks = document["blocks"]
    return [ "blocks" ] unless blocks.is_a?(Array) && blocks.all?(Hash)

    list << "too_many_blocks:#{BLOCKS_MAX}" if blocks.size > BLOCKS_MAX
    list.concat(block_problems(blocks))
    list.concat(theme_problems(document["theme"]))
    by_id = blocks.index_by { |b| b["id"] }
    orientations = document["orientations"]
    return list << "orientations" unless orientations.is_a?(Hash) && orientations.keys.sort == %w[landscape portrait]

    orientations.each { |name, layout| list.concat(layout_problems(name, layout, by_id)) }
    list.uniq
  end

  # { bloc => { langue => Document } } des blocs « Texte » : documents enregistrés, sinon texte d'avant converti à la
  # lecture (RichText::Translations.document, sans perte, rien de réécrit). Langues vides omises.
  def text_documents
    blocks = document["blocks"]
    return {} unless blocks.is_a?(Array)

    blocks.select { |b| b.is_a?(Hash) && b["kind"] == "text" }.to_h do |block|
      [ block["id"], RichText::Translations.documents(block["doc"], block["text"], **RICH_TEXT) ]
    end.compact_blank
  end

  # HTML servi à la tablette pour les blocs « Texte » qui portent un document ENREGISTRÉ : { bloc => { langue => HTML } },
  # par RichText::Translations.kiosk_html (liens en texte avec leur adresse). {} si aucun : la clé « html » de la part
  # apparence est alors absente et l'empreinte d'une mise en page d'avant ne change pas.
  def text_html(values)
    blocks = document["blocks"]
    return {} unless blocks.is_a?(Array)

    blocks.select { |b| b.is_a?(Hash) && b["kind"] == "text" && b["doc"].is_a?(Hash) && b["doc"].present? }.to_h do |block|
      docs = RichText::Translations.documents(block["doc"], {}, **RICH_TEXT)
      [ block["id"], docs.transform_values { |doc| RichText::Translations.kiosk_html(doc, values: values) } ]
    end.compact_blank
  end

  # Document dont chaque bloc « Texte » à documents a son texte brut réécrit depuis eux (TextRenderer, `values` : entité et
  # site ; une donnée sans valeur disparaît sans trou). Une langue sans document disparaît du texte brut. Documents
  # invalides : rien de réécrit (la validation les refusera).
  def self.with_texts_from_docs(document, values)
    return document unless document.is_a?(Hash) && document["blocks"].is_a?(Array)

    blocks = document["blocks"].map do |block|
      next block unless block.is_a?(Hash) && block["kind"] == "text" && block["doc"].is_a?(Hash)

      docs, texts = RichText::Translations.assign(block["doc"], **RICH_TEXT, values: values)
      block.merge("doc" => docs, "text" => texts)
    rescue RichText::Document::Invalid
      block
    end
    document.merge("blocks" => blocks)
  end

  private

  def closed?(hash, level) = (hash.keys - KEYS.fetch(level)).empty?

  def block_problems(blocks)
    list = []
    ids = blocks.map { |b| b["id"] }
    list << "duplicate_id" if ids.uniq.size != ids.size
    SINGLE.each { |kind| list << "single:#{kind}" if blocks.count { |b| b["kind"] == kind } > 1 }
    blocks.each do |block|
      id = block["id"].to_s
      next list << "keys:block" unless closed?(block, "block")
      next list << "block_id" unless id.match?(ID)
      next list << "kind:#{id}" unless KINDS.include?(block["kind"])

      props = block["props"] || {}
      list << "props:#{id}" unless props.is_a?(Hash) && props.all? { |k, v| PROPS[k]&.include?(v) }
      # G5 du bloc « Texte » : « doc » n'appartient qu'au bloc « text » ; ailleurs (logo, image, espace…),
      # refusé avant les règles du texte (après celles des props, revue de code ga-m1), jamais stocké sans validation.
      next list << "doc:#{id}" if block.key?("doc") && block["kind"] != "text"

      list.concat(text_problems(block))
    end
    list
  end

  def text_problems(block)
    text = block["text"]
    return [] if text.nil? && !TEXT_KINDS.include?(block["kind"])
    return [ "text:#{block['id']}" ] unless TEXT_KINDS.include?(block["kind"]) && text.is_a?(Hash)
    return [ "text_locale:#{block['id']}" ] unless (text.keys - LOCALES).empty? && text.values.all?(String)

    max = TEXT_MAX.fetch(block["kind"])
    list = []
    list << "text_length:#{block['id']}:#{max}" if typed_lengths(block).any? { |length| length > max }
    list.concat(doc_problems(block)).uniq
  end

  # Longueur de ce que l'administrateur a TAPÉ (revue de code tx-m1, tranché par Axionyx le 08/12 07h18) : pour un bloc à
  # documents, le texte du document, une donnée comptée comme sa balise « {{tenant.name}} », jamais le texte brut réécrit
  # avec le nom (un nom d'entité long ne fait pas d'erreur) ; sinon le texte brut.
  def typed_lengths(block)
    docs = block["doc"]
    return block["text"].values.map(&:length) unless block["kind"] == "text" && docs.is_a?(Hash) && docs.present?

    docs.values.map { |doc| typed_length(doc) }
  end

  def typed_length(node)
    return 0 unless node.is_a?(Hash)

    case node["type"]
    # Points de code en NFC, NUL ôté, comme RichText::Document et le compteur du Studio (char_limit.ts, Axionyx 08h57).
    # Jamais moins que RichText::Document (kn-m1, tranché par Axionyx 09/12 08:54Z) : le Studio ne laisse rien taper
    # que l'enregistrement refuserait ; U+0958 (NFC en fait deux) compte donc 2.
    when "text" then node["text"].to_s.delete("\u0000").unicode_normalize(:nfc).length
    when "variable" then "{{#{node.dig('attrs', 'key')}}}".length
    when "hardBreak" then 1
    else Array(node["content"]).sum { |child| typed_length(child) }
    end
  end

  # Documents du bloc « Texte » : seulement sur un bloc de type text, une langue connue par document, chacun valide pour
  # le profil « layout » (marques, couleurs et longueur du profil ; aucune taille, police ni alignement : ceux du bloc).
  def doc_problems(block)
    docs = block["doc"]
    return [] if docs.nil?
    return [ "doc:#{block['id']}" ] unless block["kind"] == "text" && docs.is_a?(Hash) && (docs.keys - LOCALES).empty?

    docs.each_value { |doc| RichText::Document.parse(doc, **RICH_TEXT) }
    []
  rescue RichText::Document::Invalid => e
    # Trop long pour RichText::Document : la phrase de longueur du bloc, jamais « Texte invalide » (kn-m1).
    [ e.errors == [ "rich_text.too_long" ] ? "text_length:#{block['id']}:#{TEXT_MAX.fetch('text')}" : "doc:#{block['id']}" ]
  end

  def theme_problems(theme)
    return [ "theme" ] unless theme.is_a?(Hash)
    return [ "keys:theme" ] unless closed?(theme, "theme")

    list = []
    %w[primary surface ink].each { |key| list << "color:#{key}" unless theme[key].to_s.match?(ColorContrast::HEX) }
    THEME_CHOICES.each { |key, choices| list << "theme:#{key}" unless choices.include?(theme[key]) }
    return list if list.any?

    # Texte du thème sur la surface, et encre posée sur la couleur principale (boutons, bandeau).
    list << "contrast:ink_surface" if ColorContrast.ratio(theme["ink"], theme["surface"]) < ColorContrast::AA
    # La couleur de marque n'est jamais refusée (décision du 02/12 20h31) : bouton sur la carte claire et thème sombre
    # passent par une variante calculée, que l'admin peut remplacer par une couleur conforme.
    list.concat(variant_problems(theme, "primary_light", :light))
    list.concat(variant_problems(theme, "primary_dark", :dark))
  end

  # Variante choisie par l'admin : conforme à son usage ; sans choix, la variante calculée (refus seulement si aucune).
  def variant_problems(theme, key, usage)
    chosen = theme[key]
    return [ "color:#{key}" ] unless chosen.nil? || chosen.to_s.match?(ColorContrast::HEX)
    return [ "contrast:#{key}" ] if chosen && !variant_ok?(chosen, theme, usage)
    return [ "contrast:#{key}_none" ] if chosen.nil? && computed_variant(theme, usage).nil?

    []
  end

  # Variantes calculées sur les cartes RÉELLES du kiosque (carte claire #ffffff, carte sombre #2d3035), là où le bouton
  # est posé : la tablette n'applique pas theme["surface"] (revue F-M2 du 02/12 22h53 : avec surface #000000, #ffd100
  # passait pour conforme et servait de bouton sur la carte blanche à 1,5:1). Même calcul que la tablette (appearance.ts).
  def variant_ok?(hex, _theme, usage)
    usage == :light ? ColorContrast.light_ok?(hex) : ColorContrast.dark_ok?(hex)
  end

  def computed_variant(theme, usage)
    usage == :light ? ColorContrast.light_variant(theme["primary"]) : ColorContrast.dark_variant(theme["primary"])
  end

  def layout_problems(name, layout, by_id)
    return [ "layout:#{name}" ] unless layout.is_a?(Hash) && TEMPLATES.key?(layout["template"]) && layout["zones"].is_a?(Hash)

    return [ "keys:layout:#{name}" ] unless closed?(layout, "layout")

    zones = layout["zones"]
    list = []
    allowed = TEMPLATES.fetch(layout["template"])
    (zones.keys - allowed).each { |zone| list << "zone:#{name}:#{zone}" }
    placed = []
    zones.slice(*allowed).each do |zone, ids|
      next list << "zone:#{name}:#{zone}" unless ids.is_a?(Array)

      list << "zone_full:#{name}:#{zone}:#{ZONE_MAX.fetch(zone)}" if ids.size > ZONE_MAX.fetch(zone)
      ids.each { |id| by_id.key?(id) ? placed << id : list << "unknown_block:#{name}:#{id}" }
    end
    list << "placed_twice:#{name}" if placed.uniq.size != placed.size
    kinds = placed.map { |id| by_id.dig(id, "kind") }
    REQUIRED.each { |kind| list << "missing_required:#{name}:#{kind}" unless kinds.include?(kind) }
    list
  end
end
