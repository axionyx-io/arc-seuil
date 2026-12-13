# frozen_string_literal: true

# Parcours du kiosque d'un type de visiteur en graphe versionné (V2 point 14, ADR-0032 proposée) : un document JSON
# { version: 1, nodes: [...], edges: [...] } que le back-office dessine, que la tablette joue (app/frontend/lib/journey.ts)
# et que le serveur rejoue à l'arrivée (Journey::Path). Les deux évaluateurs passent les mêmes épreuves
# (spec/fixtures/journeys).
module Journey
  VERSION = 1
  KINDS = %w[start step branch end].freeze
  # Document qu'on ne peut pas jouer (sans début, boucle, aiguillage sans issue) : le validateur l'aurait refusé.
  class InvalidDocument < StandardError; end

  # L'étape « safety » d'un type a-t-elle quelque chose à montrer ? (sans texte ni vidéo, elle est sautée). Seule lecture
  # du contenu des consignes pour décider de l'étape (décision Axionyx 03/12 00h38 : hors de Journey::, aucun appel).
  # Contenu PUBLIÉ pour ce site (part « texts », lot 3 ; sans publication, lecture directe) : texte dans la langue du
  # visiteur ou, à défaut, dans la langue par défaut (TextsPart.safety_text), ou vidéo. Un texte dans une seule autre
  # langue ne donne jamais une étape vide (ess-m1, Axionyx 07/12 22h00).
  def self.safety_content?(visitor_type, site_tenant, locale = I18n.locale)
    TextsPart.safety_text(visitor_type, site_tenant, locale).present? || TextsPart.safety_video(visitor_type, site_tenant).present?
  end

  # Document v1 bien formé au sens de l'évaluateur (Path) : tableaux de nœuds (objets à id texte) et d'arêtes (objets).
  def self.well_formed?(document)
    document.is_a?(Hash) && document["nodes"].is_a?(Array) && document["edges"].is_a?(Array) &&
      document["nodes"].all? { |node| node.is_a?(Hash) && node["id"].is_a?(String) } && document["edges"].all?(Hash)
  end
end
