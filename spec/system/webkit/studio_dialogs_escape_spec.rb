# frozen_string_literal: true

require "rails_helper"

# Décision Axionyx du 02/12 23h37 (BLOQUANT WebKit/Firefox du contrôle au geste de la coquille) : Échap ferme chaque
# dialogue d'action du Studio SANS effet, même après une première validation (returnValue conservé hors Chromium ;
# openDialog le remet à ""). Dans WebKit : « Publier… », « Annuler la programmation », « Publier maintenant » (bandeau),
# « Revenir à cette version ». Exigences couvertes : V2-18 E2-E4 (programmer, modifier, annuler), retour arrière.
RSpec.describe "Passe Safari (WebKit) : Échap n'exécute aucune action du Studio", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:part) do
    Module.new do
      class << self
        attr_accessor :draft
      end
      def self.preview(_site_tenant) = { "title" => draft.to_s }
      def self.served_now(_site_tenant) = { "title" => "en service" }
      def self.freeze!(site_tenant) = preview(site_tenant)
      def self.serve(_part, _site_tenant) = {}
      def self.check(_site_tenant) = []
    end
  end

  before do
    driven_by :webkit_desktop
    part.draft = "v1"
    KioskPublication.register(:demo, part)
    map_groups!(acme)
  end

  after { KioskPublication.unregister(:demo) }

  def releases = with_tenant(acme) { KioskRelease.order(:number).pluck(:number, :state, :publish_at) }

  def escape_closes
    expect(page).to have_css("dialog[open]")
    find("dialog[open]").send_keys(:escape)
    expect(page).to have_no_css("dialog[open]")
    sleep 0.3 # laisse partir une requête qui partirait à tort
  end

  it "Échap après une vraie validation : rien n'est publié, programmé, annulé ni republié" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/studio"
    # 1. une VRAIE publication d'abord (dialogue validé une fois)
    find("[data-testid='open-publish']").click
    within("dialog[open]") do
      choose "Maintenant"
      click_button "Publier maintenant"
    end
    expect(page).to have_content("Version publiée : n°1")
    part.draft = "v2"
    refresh
    # 2. « Publier… » rouvert, programmation saisie, Échap
    find("[data-testid='open-publish']").click
    within("dialog[open]") do
      choose "Dans … min"
      fill_in "Délai en minutes", with: "45"
    end
    before = releases
    escape_closes
    expect(releases).to eq(before)
    # 3. une vraie programmation, puis « Annuler » du bandeau + Échap
    find("[data-testid='open-publish']").click
    within("dialog[open]") do
      choose "Dans … min"
      fill_in "Délai en minutes", with: "30"
      click_button "Programmer"
    end
    expect(page).to have_css("[data-testid='scheduled-bar']")
    before = releases
    within("[data-testid='scheduled-bar']") { click_button "Annuler" }
    escape_closes
    within("[data-testid='scheduled-bar']") { click_button "Publier maintenant" }
    escape_closes
    expect(releases).to eq(before)
    expect(page).to have_css("[data-testid='scheduled-bar']")
    # 4. « Revenir à cette version » + Échap
    find("[data-testid='history-toggle']").click
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) } # n°1 devient remplacée
    refresh
    find("[data-testid='history-toggle']").click
    within("[data-testid='history'] tr[data-number='1']") { click_button "Revenir à cette version" }
    before = releases
    escape_closes
    expect(releases).to eq(before)
  end
end
