# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-05 : l'hôte ouvre « Mes notifications » depuis son compte, choisit son assistant ; l'assistant
# voit l'hôte dans ses délégations et prépare une visite pour lui.
RSpec.describe "Mes notifications et assistant (NOT-05)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "choisit un assistant, qui prépare ensuite une visite pour l'hôte" do
    sign_in_through_ui("d.favre") # compte de l'assistant projeté une première fois
    Capybara.reset_sessions!
    sign_in_through_ui("b.keller")
    find("[data-testid='account-menu']").click
    click_link "Mes notifications"
    fill_in "Chercher un collègue (3 lettres au moins)", with: "Fav"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='delegate-current']", text: "David Favre")

    Capybara.reset_sessions!
    sign_in_through_ui("d.favre")
    find("[data-testid='account-menu']").click
    click_link "Mes notifications"
    expect(page).to have_css("[data-testid='delegators']", text: User.find_by!(login: "b.keller").name)
    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    select User.find_by!(login: "b.keller").name, from: "Visite pour"
    fill_in "Date", with: 2.days.from_now.to_date.iso8601
    within("[data-testid='visitors']") { find("input[aria-label='Nom']").fill_in(with: "Curie") }
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Curie")
    expect(with_tenant(acme) { Visit.sole.host_user.login }).to eq("b.keller")
  end
end
