# frozen_string_literal: true

require "rails_helper"
require "prism"

# Exigences couvertes : V2 points 15 et 18 (revue de a0c7e2ba, H-M1 ; décision d'Axionyx du 02/12 23h46). Complément
# STATIQUE de la garde à l'exécution (published_content_readers_spec.rb, qui juge le rendu des lecteurs déclarés) : tout
# fichier Ruby de app/ et lib/ est analysé par Prism ; chaque appel ou clé qui lit le BROUILLON d'un contenu visiteur
# (confidentialité, textes du site, consignes et vidéo de sécurité, lieux d'attente, types de règlement présentés,
# règlements actifs, colonnes brutes) doit se trouver dans une MÉTHODE de la liste blanche, justifiée ; sinon la spec
# échoue avec fichier:ligne. Un nouveau lecteur, déclaré ou non à l'exécution, est donc vu.
# Règles et analyseur, hors du groupe d'exemples (le visiteur Prism garde son état dans des variables d'instance).
module PublishedContentStatic
  # Noms de méthode qui lisent le brouillon, quel que soit le receveur.
  DRAFT_METHODS = %i[privacy privacy_text privacy_doc privacy_documents safety_text safety_documents text_documents safety_text_i18n safety_doc_i18n safety_video
                     entrance_waiting_area waiting_area_i18n policy_kinds texts_doc].freeze
  # Clés (symbole ou chaîne) qui désignent ces données dans une colonne brute, un JSON ou un to_h : relevées partout.
  DRAFT_KEYS = %w[privacy_text privacy_doc safety_text_i18n safety_doc_i18n safety_video waiting_area_i18n policy_kinds texts_doc].freeze
  # Clé trop générique pour être relevée partout : seulement quand elle est LUE ([], dig, fetch, slice, read_attribute…).
  GENERIC_KEYS = %w[texts].freeze
  READ_CALLS = %i[[] dig fetch slice values_at read_attribute pluck].freeze
  # Textes du site lus par SiteSettings#text(:clé) (ou tout appel « text » sur des réglages).
  SITE_TEXT_KEYS = %w[waiting_area instructions badge_instructions welcome farewell].freeze

  # Méthode (Constante#méthode ; Constante.méthode pour def self.) → pourquoi elle peut lire le brouillon.
  ALLOWED = {
    # La part elle-même : figer le brouillon (preview, freeze!) et le lire en direct tant qu'AUCUNE version n'est publiée (G1).
    "TextsPart#draft_json" => "fige le brouillon (preview du Studio, freeze! de publish!)",
    "TextsPart#privacy_texts" => "aide de draft_json",
    "TextsPart#safety_texts" => "aide de draft_json",
    "TextsPart#site_texts" => "repli G1 sans publication",
    "TextsPart#privacy_by_locale" => "repli G1 sans publication",
    "TextsPart#safety_text" => "repli G1 sans publication",
    "TextsPart#safety_video" => "repli G1 sans publication",
    "TextsPart#safety_video_for" => "repli G1 sans publication",
    "TextsPart#video_published?" => "cherche une vidéo dans les versions publiées (clé « video » du JSON)",
    "TextsPart#waiting_area" => "repli G1 sans publication",
    "TextsPart#policy_kinds" => "repli G1 sans publication",
    # Définitions et validations des modèles (le brouillon lui-même).
    "Tenant#privacy" => "définition de l'accesseur", "Tenant#privacy_text_valid" => "validation",
    # V2 point 15 (contenu riche) : documents du brouillon (éditeur de l'écran Entité) et leur validation.
    "Tenant#privacy_documents" => "définition de l'accesseur (documents du brouillon, texte d'avant converti à la lecture)",
    "Tenant#privacy_documents_valid" => "validation",
    "TextsPart#privacy_shown" => "repli G1 sans publication (sinon la part publiée)",
    "PrivacyNotice#direct_text" => "entité sans aucun site : aucune publication possible (G1)",
    "PrivacyNotice#direct_locale" => "entité sans aucun site : aucune publication possible (G1)",
    "PrivacyNotice#direct_document" => "entité sans aucun site : aucune publication possible (G1)",
    "VisitorType#safety_text" => "définition de l'accesseur", "VisitorType#safety_text_valid" => "validation",
    "VisitorType#safety_documents" => "définition de l'accesseur (documents du brouillon, texte d'avant converti à la lecture)",
    "VisitorType#safety_documents_valid" => "validation",
    "TextsPart#safety_shown" => "repli G1 sans publication (sinon la part publiée)",
    "Site#entrance_waiting_area" => "définition de l'accesseur", "Site#entrances_valid" => "validation",
    "SiteSettings#text" => "définition de l'accesseur", "SiteSettings#to_h" => "sérialisation (enregistrement des réglages)",
    # V2 point 15 (contenu riche) : documents du brouillon (fiche du site) et leur validation.
    "SiteSettings#text_documents" => "définition de l'accesseur (documents du brouillon, texte d'avant converti à la lecture)",
    "SiteSettings#rich_text_changes" => "écriture du brouillon depuis l'éditeur riche (fiche du site)",
    "SiteSettings#normalized_texts_doc" => "sérialisation (enregistrement des réglages)",
    "SiteSettings#texts_valid" => "validation", "SiteSettings#texts_doc_valid" => "validation",
    "TextsPart#site_text_shown" => "repli G1 sans publication (sinon la part publiée)",
    "TextsPart#site_texts_served" => "repli G1 sans publication (sinon la part publiée, site_doc)",
    "TextsPart#entrance_waiting_document" => "repli G1 sans publication (sinon la part publiée, entrances_doc)",
    "Site.waiting_area_documents" => "conversion de l'entrée REÇUE de l'appelant (part publiée ou brouillon de la fiche du site)",
    "SiteSettings (corps)" => "déclaration des attributs et de leur validation",
    "Site (corps)" => "entrée par défaut (structure, lieu d'attente vide)",
    "VisitorType (corps)" => "déclaration de la vidéo et de son cycle de vie (purge conditionnelle à la publication)",
    "SiteTenant#theme" => "thème brut ; ses textes sont remplacés par TextsPart dans KioskConfiguration et ThemesController " \
                         "(rendu identique prouvé par la garde à l'exécution)",
    "TextsPart#policies" => "repli G1 sans publication (Policy.active)",
    # Repli d'un objet sans entité rattachée (aucune publication possible).
    "CheckIn#waiting_area" => "passage sans entité rattachée au site : aucune publication possible",
    "SafetyBriefing#default_site_tenant" => "nom de méthode seulement (résout un site, ne lit aucun texte)",
    # Copies et modèles du back-office (brouillon vers brouillon).
    "SiteSettingsCopy" => "copie de réglages entre sites (back-office)",
    "VisitorTypeTemplate" => "modèles de types entre entités (back-office)",
    # Lot 4 G (rebase du lot 3 sur 8a4999ac) : la mise en page est un brouillon de la part apparence.
    "KioskLayoutDocument.from_theme" => "amorce le BROUILLON de la mise en page (part apparence) depuis le thème et le texte " \
                                        "d'accueil ; n'atteint la tablette qu'à « Publier » (KioskLayout.draft_for)"
  }.freeze
  # Écrans du back-office : ils ÉDITENT le brouillon (jamais servis à un visiteur). Préfixe de constante, justifié.
  ALLOWED_NAMESPACES = { "App::Admin::" => "écrans d'administration qui éditent le brouillon" }.freeze

  # Visiteur Prism : relève [label de la méthode englobante, ligne, forme] de chaque lecture du brouillon.
  class DraftReadFinder < Prism::Visitor
    attr_reader :hits

    def initialize
      @scope = []
      @method = nil
      @hits = []
      super
    end

    def visit_class_node(node) = within(node.constant_path.slice) { super }
    def visit_module_node(node) = within(node.constant_path.slice) { super }

    def visit_def_node(node)
      previous = @method
      @method = "#{@scope.join("::")}#{node.receiver ? "." : "#"}#{node.name}"
      super
    ensure
      @method = previous
    end

    def visit_call_node(node)
      published = node.receiver&.slice.to_s.match?(/\A(::)?TextsPart\z/) # la part publiée elle-même
      hit(node, "appel #{node.name}") if DRAFT_METHODS.include?(node.name) && !published
      hit(node, "appel text(…)") if node.name == :text && !published && (node.receiver&.slice.to_s.include?("settings") || site_text_argument?(node))
      hit(node, "lecture de la clé texts") if READ_CALLS.include?(node.name) && literal_arguments(node).intersect?(GENERIC_KEYS)
      hit(node, "Policy.#{node.name}") if policy_receiver?(node) && (%i[active current_for].include?(node.name) || active_filter?(node))
      super
    end

    def visit_symbol_node(node)
      hit(node, "clé :#{node.unescaped}") if DRAFT_KEYS.include?(node.unescaped)
      super
    end

    def visit_string_node(node)
      hit(node, "clé \"#{node.unescaped}\"") if DRAFT_KEYS.include?(node.unescaped)
      super
    end

    private

    def within(name)
      @scope.push(name)
      yield
    ensure
      @scope.pop
    end

    # Hors de toute méthode : « Constante (corps) » (déclarations, rappels, constantes).
    def hit(node, form) = @hits << [ @method || "#{@scope.join("::")} (corps)", node.location.start_line, form ]
    def literal_arguments(node) = node.arguments&.arguments.to_a.filter_map { |a| a.unescaped if a.is_a?(Prism::SymbolNode) || a.is_a?(Prism::StringNode) }
    def site_text_argument?(node) = literal_arguments(node).first.then { |k| k && SITE_TEXT_KEYS.include?(k) }
    def policy_receiver?(node) = node.receiver&.slice.to_s.match?(/\A(::)?Policy\z/)

    def active_filter?(node)
      %i[where find_by find_by! exists? find_each].include?(node.name) &&
        node.arguments&.arguments.to_a.any? { |a| a.is_a?(Prism::KeywordHashNode) && a.elements.any? { |e| e.key.slice.delete_suffix(":") == "active" } }
    end
  end
end

RSpec.describe "Contenu visiteur : aucune lecture du brouillon hors des méthodes autorisées (analyse statique)" do
  def scan(source) = PublishedContentStatic::DraftReadFinder.new.tap { |f| Prism.parse(source).value.accept(f) }.hits

  def allowed?(label)
    PublishedContentStatic::ALLOWED.key?(label) || PublishedContentStatic::ALLOWED.key?(label.delete_suffix(" (corps)").split(/[#.]/).first) ||
      PublishedContentStatic::ALLOWED_NAMESPACES.keys.any? { |ns| label.start_with?(ns) }
  end

  it "aucune lecture du brouillon d'un contenu visiteur hors d'une méthode autorisée (app/ et lib/)" do
    offenders = Dir.glob(Rails.root.join("{app,lib}/**/*.rb")).sort.flat_map do |path|
      relative = Pathname(path).relative_path_from(Rails.root).to_s
      next [] if relative.start_with?("lib/rubocop/") # règles de style : noms de méthode cités dans un motif

      scan(File.read(path)).reject { |label, _, _| allowed?(label) }.map { |label, line, form| "#{relative}:#{line} #{label} (#{form})" }
    end
    expect(offenders).to eq([]), "Lire ces contenus par TextsPart (version publiée), ou justifier la méthode dans PublishedContentStatic::ALLOWED :\n#{offenders.join("\n")}"
  end

  it "attrape les formes connues de contournement (contrôle de l'analyse)" do
    forms = {
      "tenant.privacy :fr" => "class A; def x = tenant.privacy :fr; end",
      "colonne brute" => "class A; def x = tenant[:privacy_text]; end",
      "read_attribute" => "class A; def x = tenant.read_attribute(\"privacy_text\"); end",
      "dig texts" => "class A; def x = st.settings.dig(\"texts\", \"welcome\"); end",
      "s.text" => "class A; def x; s = st.site_settings; s.text(:welcome); end; end",
      "to_h policy_kinds" => "class A; def x = st.site_settings.to_h[\"policy_kinds\"]; end",
      "lieu d'entrée" => "class A; def x = site.entrance(k)[\"waiting_area_i18n\"]; end",
      "Policy.active" => "class A; def x = Policy.active.where(kind: k); end",
      "Policy.where(active:)" => "class A; def x = Policy.where(active: true); end",
      "vidéo" => "class A; def x = type.safety_video.blob; end",
      "TextsPart || brouillon" => "class A; def x = TextsPart.privacy(st, :fr) || tenant.privacy(:fr); end",
      "pluck" => "class A; def x = Tenant.pluck(:privacy_text); end"
    }
    missed = forms.reject { |_, source| scan(source).any? }
    expect(missed.keys).to eq([])
  end

  it "la liste blanche ne garde que des méthodes ou constantes qui existent" do
    missing = PublishedContentStatic::ALLOWED.keys.reject do |label|
      klass, sep, name = label.delete_suffix(" (corps)").rpartition(/[#.]/)
      next Object.const_defined?(name) if sep.empty?

      owner = klass.constantize
      owner = owner.singleton_class if sep == "."
      owner.method_defined?(name) || owner.private_method_defined?(name) || owner.singleton_class.method_defined?(name) ||
        owner.singleton_class.private_method_defined?(name)
    end
    expect(missing).to eq([])
  end
end
