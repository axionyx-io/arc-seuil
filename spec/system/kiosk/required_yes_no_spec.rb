# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-05, KIO-04
# Audit neutre du 26/11 : « une case à cocher obligatoire oblige à cocher : un oui/non ne peut pas être répondu non ».
# Un oui/non OBLIGATOIRE se répond par « Oui » ou « Non » (deux choix) ; la réponse « Non » est acceptée et gardée.
RSpec.describe "Kiosque : oui/non obligatoire", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.where.not(key: "delivery").destroy_all
      VisitorType.find_by!(key: "delivery").update!(flow: %w[identity host form summary])
      create(:form_field, visitor_type: VisitorType.find_by!(key: "delivery"), key: "parking", kind: "boolean", requirement: "required",
                          label_i18n: { "fr" => "Véhicule sur le parking" })
    end
  end

  it "accepte « Non » comme réponse à un oui/non obligatoire" do
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    fill_in "Prénom", with: "Léo"
    fill_in "Nom", with: "Livreur"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
    within("[data-field='parking']") { choose "Non" }
    click_button "Continuer"
    expect(page).to have_css("[data-testid='summary']")
    expect(with_tenant(acme) { CheckIn.sole.answers }).to include("parking" => false)
  end
end
