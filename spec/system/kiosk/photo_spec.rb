# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-11, RGPD-03 : l'administrateur active la photo pour son entité ; au kiosque (caméra simulée),
# le visiteur lit le texte du consentement, coche, prend la photo et arrive ; celui qui refuse arrive sans photo ; la
# réception voit le lien « Photo » au registre.
RSpec.describe "Photo du visiteur au kiosque (KIO-11, RGPD-03)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.where.not(key: "delivery").destroy_all
      VisitorType.find_by!(key: "delivery").update!(flow: %w[identity host photo summary])
    end
  end

  def walk_in(name)
    visit "/kiosk"
    click_button "Je n'ai pas de rendez-vous"
    fill_in "Prénom", with: "Léo"
    fill_in "Nom", with: name
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
  end

  it "s'active dans l'administration de l'entité" do
    sign_in_through_ui("b.keller")
    click_link "Entité"
    check "Photo des visiteurs au kiosque, avec leur consentement explicite (écran « Photo » du parcours)"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(acme.reload.photo_enabled).to be(true)
  end

  it "prend la photo avec le consentement du visiteur, arrive sans photo s'il refuse, et la montre à la réception" do
    acme.update!(photo_enabled: true)
    driven_by :ipad_camera
    code = create(:kiosk, site: site).issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"

    walk_in("Photographié")
    expect(page).to have_css("[data-testid='photo-consent']", text: "J'accepte que ma photo soit prise par Acme SA")
    expect(page).to have_no_css("[data-testid='photo-take']") # rien sans consentement
    expect_accessible("kiosque photo, avant consentement (KIO-11)")
    find("[data-testid='photo-consent'] input").click
    expect(page).to have_button("Prendre la photo", disabled: false)
    expect_accessible("kiosque photo, caméra ouverte (KIO-11)")
    click_button "Prendre la photo"
    click_button "Continuer"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")

    walk_in("Refusant")
    click_button "Continuer sans photo"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    expect(with_tenant(acme) { CheckIn.order(:id).map { |c| c.photo.attached? } }).to eq([ true, false ])

    driven_by :playwright
    Capybara.reset_sessions!
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" }
    expect(page).to have_css("[data-testid='registry-photo']", count: 1)
  end
end
