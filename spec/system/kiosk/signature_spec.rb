# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : règlement lu et signé au doigt (KIO-05)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité du site" },
                      body_i18n: { "fr" => "# Casque\n#{"Port du casque **obligatoire**.\n\n" * 30}<script>alert(1)</script>" })
    end
  end

  it "impose la lecture jusqu'en bas, enregistre la signature, puis ne la redemande pas" do
    dialogs = []
    page.driver.with_playwright_page { |playwright| playwright.on("dialog", ->(dialog) { dialogs << dialog.message && dialog.dismiss }) }
    activate_kiosk(create(:kiosk, site: site))
    2.times do |round|
      click_button "Je n'ai pas de rendez-vous"
      click_button "Visiteur"
      fill_in "Prénom", with: "Marie"
      fill_in "Nom", with: "Curie"
      fill_in "E-mail", with: "marie@radium.example"
      click_button "Continuer"
      fill_in "host-query", with: "Fav"
      click_button "David Favre"
      if round.zero?
        expect(page).to have_button("J'ai lu et j'accepte", disabled: true)
        read_policy_to_end
        sign_on_pad
        click_button "J'ai lu et j'accepte"
      end
      expect(page).to have_css("[data-testid='summary']")
      click_button "Terminer"
      leave_open_check_ins!(acme, site) # elle part ; revient plus tard (un seul passage ouvert, URG-01/REC-05)
    end
    expect(with_tenant(acme) { [ Signature.count, CheckIn.count ] }).to eq([ 1, 2 ])
    expect(dialogs).to eq([])
  end
end
