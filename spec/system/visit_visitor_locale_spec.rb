# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-13 (contrôle qualité du 28/11, Axionyx 20h19), VIS-01, VIS-08, VIS-10.
# « Nouvelle visite » : un champ « Langue du visiteur » par visiteur (visite de groupe comprise), par défaut la langue de
# l'entité ou celle mémorisée sur le contact du carnet ; la valeur choisie part avec la visite et décide de l'invitation.
# « Modifier » : la langue de chaque visiteur se change avec la visite.
RSpec.describe "Langue du visiteur au formulaire de visite (ADM-13)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def participations = with_tenant(acme) { VisitVisitor.order(:id).to_a }

  it "propose la langue de l'entité, envoie la langue choisie et la mémorise sur le contact" do
    sign_in_through_ui("a.martin")
    click_link "Visites"
    click_link "Nouvelle visite"
    within("[data-testid='visitors']") do
      expect(page).to have_select("Langue du visiteur", selected: "Français", options: %w[Français Deutsch English])
      find("input[aria-label='Nom']").fill_in(with: "Muster")
      find("input[aria-label='E-mail']").fill_in(with: "hans@muster.example")
      select "Deutsch", from: "Langue du visiteur"
    end
    expect_accessible("Nouvelle visite avec la langue du visiteur")
    fill_in "Date", with: 3.days.from_now.to_date.iso8601
    click_button "Enregistrer la visite"
    expect(page).to have_css("[role='status']", text: "Visite enregistrée")
    expect(participations.sole.locale).to eq("de")
    expect(with_tenant(acme) { participations.sole.visitor.locale }).to eq("de")
    expect(with_tenant(acme) { Notification.where(template: "visitor_mailer.invitation").sole.locale }).to eq("de")
  end

  it "propose par défaut la langue mémorisée du contact du carnet, puis la change à la modification" do
    contact = with_tenant(acme) { create(:visitor, first_name: "Hans", last_name: "Muster", email: "hans@muster.example", locale: "de") }
    sign_in_through_ui("a.martin")
    visit "/app#/visits/new?visitor=#{contact.public_id}"
    within("[data-testid='visitors']") { expect(page).to have_select("Langue du visiteur", selected: "Deutsch") }
    fill_in "Date", with: 3.days.from_now.to_date.iso8601
    click_button "Enregistrer la visite"
    expect(page).to have_css("[role='status']", text: "Visite enregistrée")
    participation = participations.sole
    expect(participation.locale).to eq("de")

    visit "/app#/visits/#{with_tenant(acme) { participation.visit.public_id }}"
    within("[data-testid='edit-languages']") { select "English", from: "Hans Muster" }
    expect_accessible("Modifier la visite : langue des visiteurs")
    fill_in "edit-time", with: "15:00"
    click_button "Enregistrer les modifications"
    expect(page).to have_text("Visite modifiée")
    expect(with_tenant(acme) { [ participation.reload.locale, contact.reload.locale ] }).to eq(%w[en en])
    expect(with_tenant(acme) { Notification.where(template: "visitor_mailer.updated").sole.locale }).to eq("en")
  end

  it "donne un champ de langue à chaque invité d'une visite de groupe" do
    sign_in_through_ui("a.martin")
    click_link "Visites"
    click_link "Nouvelle visite"
    click_button "Ajouter un visiteur"
    within("[data-testid='visitors']") do
      expect(page).to have_select("visitor-0-locale").and have_select("visitor-1-locale")
      find_by_id("visitor-0-last_name").fill_in(with: "Muster")
      find_by_id("visitor-0-email").fill_in(with: "hans@muster.example")
      select "Deutsch", from: "visitor-0-locale"
      find_by_id("visitor-1-last_name").fill_in(with: "Doe")
      find_by_id("visitor-1-email").fill_in(with: "jane@doe.example")
      select "English", from: "visitor-1-locale"
    end
    fill_in "Date", with: 3.days.from_now.to_date.iso8601
    click_button "Enregistrer la visite"
    expect(page).to have_css("[role='status']", text: "Visite enregistrée")
    expect(participations.map(&:locale)).to eq(%w[de en])
  end
end
