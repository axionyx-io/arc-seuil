# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-05 (minimisation : seuls les champs nécessaires au type de visiteur sont demandés), ADM-05
# (champ masqué par type), KIO-04 (formulaire du kiosque défini par l'administrateur). Parcours de bout en bout :
# l'administrateur masque l'e-mail pour le type « Livreur » dans « Types de visiteurs » ; au kiosque, le livreur n'a
# plus de champ E-mail, le visiteur l'a toujours, et le téléphone (masqué par défaut) n'est demandé à personne.
RSpec.describe "Parcours : minimisation des champs par type (RGPD-05, ADM-05, KIO-04)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def identity_fields_for(type)
    click_button "Je n'ai pas de rendez-vous"
    click_button type
    expect(page).to have_field("Nom")
    labels = all("[data-testid='kiosk-screen'] label").map { |label| label.text.delete("*").strip }
    click_button "Retour"
    click_button "Retour"
    labels
  end

  it "masque l'e-mail du livreur dans l'administration, et le kiosque ne le demande plus qu'au visiteur" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Types de visiteurs" }
    within("[data-testid='visitor-types']") { click_link "Livreur" }
    within("[data-field='email']") { find("select").select("Masqué") }
    expect(page).to have_content("Modifications enregistrées.")
    expect(with_tenant(acme) { VisitorType.find_by!(key: "delivery").form_fields.find_by!(key: "email").requirement }).to eq("hidden")

    activate_kiosk(create(:kiosk, site: site))
    delivery = identity_fields_for("Livreur")
    visitor = identity_fields_for("Visiteur")
    expect([ delivery & %w[Prénom Nom E-mail Téléphone], visitor & %w[Prénom Nom E-mail Téléphone] ])
      .to eq([ %w[Prénom Nom], %w[Prénom Nom E-mail] ])
  end
end
