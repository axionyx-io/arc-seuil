# frozen_string_literal: true

require "rails_helper"
require "ripper"

# Exigences couvertes : CDC §7.5 (WCAG 2.1 AA) et SECU-02 (CSP) : garde de couverture des specs transverses. Toute route
# du back-office (router.ts), tout écran du kiosque (screens.ts) et toute finalité du lien visiteur (VisitLink::PURPOSES)
# est contrôlé par axe-core, au clavier et par le robot CSP ; chaque écran du kiosque passe dans le parcours iPad
# (cibles ≥ 44 px, FR/DE/EN, paysage et portrait). Un écran nouveau sans entrée fait échouer cette spec (trou du lot 4 :
# /preferences, /admin/webhooks, écrans « safety » et « photo », questionnaire VIS-13).
RSpec.describe BackOfficeViews do
  def source(path) = Rails.root.join(path).read

  # Code seul, sans les commentaires (revue e0f606b) : une liste citée dans un commentaire ne compte pas comme parcourue.
  def code(path) = Ripper.lex(source(path)).reject { |(_, type, _)| type == :on_comment }.map { |(_, _, text)| text }.join

  let(:router_paths) { described_class.router_paths }
  let(:static_paths) { router_paths.reject { |path| path.include?(":") } }
  let(:param_paths) { router_paths.select { |path| path.include?(":") } }
  let(:sweeps) { %w[spec/system/accessibility_spec.rb spec/system/keyboard_spec.rb spec/system/csp_violations_spec.rb] }

  it "lit le routeur du back-office" do
    expect(router_paths).to include("/", "/preferences", "/admin/webhooks", "/admin/sites/:id")
    expect(router_paths.size).to be > 25
  end

  it "contrôle chaque route sans paramètre du routeur, et seulement des routes qui existent" do
    missing = static_paths - described_class::ALL
    expect(missing).to eq([]), "routes de router.ts absentes de BackOfficeViews::ALL : #{missing.join(', ')}"
    patterns = router_paths.map { |path| Regexp.new("\\A#{path.gsub(/:[a-z_]+/, '[^/]+')}\\z") }
    expect(described_class::ALL.reject { |view| patterns.any? { |pattern| pattern.match?(view) } }).to eq([])
    expect(described_class::ALL.uniq.size).to eq(described_class::ALL.size)
  end

  it "contrôle chaque route à paramètre : fiche atteinte depuis sa liste, ou exemple dédié nommé" do
    by_details = described_class::DETAILS.keys.map { |list| "#{list}/:id" }
    expect(param_paths - by_details - described_class::DEDICATED.keys).to eq([])
    expect(described_class::DETAILS.keys - described_class::ALL).to eq([])
    expect(code("spec/system/accessibility_spec.rb")).to include("/roll-call")
  end

  it "fait parcourir la même liste aux trois specs transverses" do
    sweeps.each { |file| expect(code(file)).to include("BackOfficeViews::ALL"), "#{file} n'utilise pas BackOfficeViews::ALL" }
  end

  it "contrôle chaque finalité du lien visiteur dans les trois specs transverses" do
    sweeps.each do |file|
      expect(code(file)).to include("VisitLink::PURPOSES"), "#{file} ne parcourt pas VisitLink::PURPOSES"
    end
  end

  # Chaque écran déclaré dans screens.ts est contrôlé par check_screen!(…, screen: "nom") dans le parcours iPad ; la spec
  # iPad vérifie à l'exécution que l'écran affiché (data-screen) est bien celui annoncé.
  it "fait passer chaque écran du kiosque dans le parcours iPad" do
    screens = source("app/frontend/kiosk/screens.ts")[/SCREENS: Record<string, Component> = \{(.*?)\};/m, 1].scan(/(\w+):/).flatten
    journey = source("spec/system/kiosk/ipad_journey_spec.rb").scan(/screen: "(\w+)"/).flatten.uniq
    expect(screens).to include("safety", "photo", "welcome")
    expect(screens - journey).to eq([]), "écrans du kiosque absents de ipad_journey_spec.rb : #{(screens - journey).join(', ')}"
  end
end
