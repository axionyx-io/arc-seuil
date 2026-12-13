# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10, RGPD-02
# « Réutiliser » (nouvelle visite préremplie depuis le carnet) une fiche hors du carnet de l'utilisateur — anonymisée par la
# purge (observation du contrôle qualité du 28/11) ou rangée dans un carnet qui n'est pas le sien — dit
# « introuvable » sans dire si elle existe (acquis du lot 3), jamais « Une erreur est survenue. », et sans « Réessayer »
# (relancer ne change rien) ; le formulaire reste utilisable pour saisir un visiteur.
RSpec.describe "Réutiliser une fiche hors du carnet (VIS-10)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def expect_not_found_for(visitor)
    visit "/app#/visits/new?visitor=#{visitor.public_id}"
    within("[data-testid='visit-new']") do
      expect(page).to have_css("[data-testid='load-failed']", text: "Fiche introuvable : elle n'existe pas ou n'est pas accessible avec votre compte.")
      expect(page).to have_no_content("Une erreur est survenue.")
      expect(page).to have_no_button("Réessayer")
      expect(page).to have_button("Enregistrer la visite")
      expect(find("input[aria-label='Nom']").value).to eq("")
    end
  end

  it "dit « introuvable » pour une fiche anonymisée par la purge (réception, tout le carnet)" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    gone = with_tenant(acme) do
      create(:visitor, first_name: "Paula", last_name: "Ancienne", email: "p@ex.ch").tap do |v|
        v.update!(first_name: nil, last_name: RetentionPurge::ANONYMOUS, company: nil, email: nil, phone: nil, custom_fields: nil,
                  owner_user_id: nil, anonymized_at: Time.current)
      end
    end
    expect_not_found_for(gone)
  end

  it "dit « introuvable » pour une fiche du carnet partagé, hors du carnet personnel d'un hôte" do
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    shared = with_tenant(acme) { create(:visitor, owner_user: nil, first_name: "Ève", last_name: "Curie") }
    expect_not_found_for(shared)
  end
end
