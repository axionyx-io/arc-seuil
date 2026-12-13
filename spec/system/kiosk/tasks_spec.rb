# frozen_string_literal: true

require "rails_helper"

# VIS-11 : un intervenant sans rendez-vous confirme au kiosque sa liste de tâches (consignes et EPI) après le règlement ;
# sans les obligatoires, la tablette le renvoie à l'accueil (Q-L3-8).
RSpec.describe "Kiosque : tâches de l'intervenant (VIS-11)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def start_contractor
    code = create(:kiosk, site: site).issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"
    click_button "Je n'ai pas de rendez-vous"
    click_button "Intervenant"
    fill_in "Prénom", with: "Léa"
    fill_in "Nom", with: "Monteuse"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
    expect(page).to have_css("[data-testid='tasks']", text: "consignes de sécurité")
  end

  it "fait cocher les tâches obligatoires avant d'enregistrer l'arrivée" do
    start_contractor
    expect(page).to have_button("Je confirme", disabled: true)
    all("[data-testid='tasks'] input[type='checkbox']").each(&:click)
    click_button "Je confirme"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    expect(with_tenant(acme) { Task.pluck(:confirmed_via) }).to eq(%w[kiosk kiosk])
  end

  it "renvoie à l'accueil celui qui ne peut pas confirmer, sans enregistrer d'arrivée" do
    start_contractor
    click_button "Je ne peux pas confirmer"
    expect(page).to have_css("[data-testid='tasks-refused']", text: "Adressez-vous à l'accueil")
    expect(with_tenant(acme) { CheckIn.count }).to eq(0)
  end
end
