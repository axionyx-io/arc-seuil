# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-03, ADM-06
# Audit neutre du 26/11 : « les sélecteurs de couleur du hall affichent #000000 » : un site sans couleur propre montrait
# du noir au lieu de la couleur de l'entité qui s'applique. La couleur héritée est montrée, et n'est pas recopiée sur
# le site tant que l'administrateur ne la change pas.
RSpec.describe "Administration : couleurs héritées d'un site", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#0b5a73", "accent" => "#e8a33d" }) }
  let!(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "montre la couleur de l'entité, et ne la recopie pas sur le site à l'enregistrement" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{hall.public_id}"
    expect(page).to have_field("color-primary", with: "#0b5a73")
    expect(page).to have_no_field("color-accent") # accent sans effet, retiré de l'écran (refonte visuelle 27/11, point 22)
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(hall.site_tenant_for(acme).reload.site_settings.to_h["colors"]).to eq({})
  end
end
