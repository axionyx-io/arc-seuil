# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-05, NOT-07, SECU-06, SECU-09 (décision d'Axionyx du 28/11 19h41,
# lot C). « Ouvrir le lien » depuis la fiche de visite fait agir l'accueil au nom du visiteur : une confirmation
# explicite qui nomme le visiteur passe AVANT toute ouverture. Annuler (bouton ou Échap) n'ouvre rien et n'écrit rien
# au Journal ; confirmer ouvre la page du visiteur et trace l'ouverture (visit_link.shown, mode open) avec l'acteur.
# « Copier » n'ouvre rien : pas de confirmation, toujours tracé.
RSpec.describe "Fiche de visite : confirmation avant d'ouvrir le lien du visiteur", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def open_visit
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    record = with_tenant(acme) do
      create(:visit, site: site, visitor_type: VisitorType.install_defaults!.first, host_user: User.find_by!(login: "a.martin"),
                     scheduled_at: 3.days.from_now.utc.change(hour: 9)).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      end
    end
    visit "/app#/visits/#{record.public_id}"
    record
  end

  def shown = with_tenant(acme) { AuditEvent.where(action: "visit_link.shown").order(:id).to_a }

  def click_open = within("[data-testid='visitor-links'] [data-purpose='cancel']") { click_button "Ouvrir le lien" }

  it "demande confirmation en nommant le visiteur ; Annuler et Échap n'ouvrent rien et n'écrivent rien" do
    open_visit
    windows = page.windows.size
    click_open
    confirm = find("[data-testid='visitor-link-open-confirm']")
    expect(confirm).to have_content("Vous allez ouvrir le lien personnel de ce visiteur : Marie Curie. Vous agirez en son nom.") # sans élision
    expect_accessible("confirmation d'ouverture du lien du visiteur")
    within(confirm) { click_button "Annuler" }
    expect(page).to have_no_css("[data-testid='visitor-link-open-confirm']")
    click_open
    find("[data-testid='visitor-link-open-confirm']").send_keys(:escape)
    expect(page).to have_no_css("[data-testid='visitor-link-open-confirm']")
    expect(page.windows.size).to eq(windows)
    expect(shown).to be_empty
  end

  it "ouvre la page du visiteur après confirmation et trace l'ouverture avec l'acteur" do
    open_visit
    click_open
    guest = window_opened_by { within("[data-testid='visitor-link-open-confirm']") { click_button "Ouvrir et agir en son nom" } }
    within_window(guest) { expect(page).to have_button("Annuler ma venue", disabled: true) }
    expect(shown.map { |e| [ e.actor_label, e.after_data["mode"] ] }).to eq([ %w[a.martin open] ])
  end

  it "copie sans confirmation, et trace la copie" do
    open_visit
    within("[data-testid='visitor-links'] [data-purpose='cancel']") { click_button "Copier le lien" }
    expect(page).to have_no_css("[data-testid='visitor-link-open-confirm']")
    expect(page).to have_css("[data-testid='visitor-link-issued']")
    expect(shown.map { |e| [ e.actor_label, e.after_data["mode"] ] }).to eq([ %w[a.martin copy] ])
  end
end
