# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-04, NOT-02
# Audit neutre du 26/11 : « l'éditeur de type n'a aucune case pour l'envoi de la documentation de sécurité : le réglage
# n'apparaît que dans Appliquer un modèle ».
RSpec.describe "Administration : envoi de la documentation de sécurité par type", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "coche et enregistre l'envoi de la documentation de sécurité dans l'éditeur du type" do
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link "Visiteur" }
    check "Envoyer la documentation de sécurité"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(with_tenant(acme) { VisitorType.find_by!(key: "visitor").send_safety_docs }).to be(true)
  end
end
