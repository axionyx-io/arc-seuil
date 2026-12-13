# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-05
# Audit neutre du 26/11 : « le titre Règlement à lire et signer clignote 0,1 s pour qui a déjà signé ; le bouton saute de
# 46 px après la signature ».
RSpec.describe "Kiosque : écran du règlement stable", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  TITLES_SEEN = <<~JS # rubocop:disable RSpec/LeakyConstantDeclaration
    window.__titles = [];
    new MutationObserver(() => {
      const h = document.querySelector('[data-testid=welcome]');
      if (h && window.__titles[window.__titles.length - 1] !== h.textContent.trim()) window.__titles.push(h.textContent.trim());
    }).observe(document, { subtree: true, childList: true, characterData: true });
  JS

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité du site" },
                      body_i18n: { "fr" => "# Casque\n#{"Port du casque **obligatoire**.\n\n" * 30}" })
    end
  end

  def walk_in
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    fill_in "E-mail", with: "marie@radium.example"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    click_button "David Favre"
  end

  def sign_button_top = page.evaluate_script("document.querySelector('[data-testid=sign]').getBoundingClientRect().top")

  it "garde le bouton en place pendant la lecture et la signature, et ne montre jamais le titre à qui est dispensé" do
    page.driver.with_playwright_page { |pw| pw.context.add_init_script(script: TITLES_SEEN) }
    activate_kiosk(create(:kiosk, site: site))
    walk_in
    expect(page).to have_button("J'ai lu et j'accepte", disabled: true)
    before = sign_button_top
    read_policy_to_end
    sign_on_pad
    expect(page).to have_button("J'ai lu et j'accepte", disabled: false)
    expect(sign_button_top).to eq(before)
    click_button "J'ai lu et j'accepte"
    expect(page).to have_css("[data-testid='summary']")
    click_button "Terminer"
    leave_open_check_ins!(acme, site) # elle part, puis revient (un seul passage ouvert, URG-01/REC-05)

    page.execute_script("window.__titles = []")
    walk_in # même nom et même e-mail : signature valable, écran du règlement passé
    expect(page).to have_css("[data-testid='summary']")
    expect(page.evaluate_script("window.__titles")).not_to include("Règlement à signer")
  end
end
