# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04
# Audit neutre du 26/11 : « dans l'éditeur de parcours, cocher une étape déplace les cases sous le pointeur ». Depuis la
# V2-14 le parcours se règle dans l'onglet Parcours du Studio (réécrit le 07/12, même exigence) : toucher une étape de la
# palette l'ajoute à la ligne sans déplacer les étapes de la palette sous le pointeur. Attend la coquille du Studio (lot 4).
RSpec.describe "Administration : éditeur de parcours stable", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def tops = page.evaluate_script("Array.from(document.querySelectorAll('[data-testid=journey-palette] button')).map((b) => b.getBoundingClientRect().top)")

  it "garde les étapes de la palette à leur place quand une étape est ajoutée à la ligne" do
    sign_in_through_ui("b.keller")
    open_studio_journey("Livreur")
    choose_station("Hôte")
    before = tops
    expect(before.size).to be >= 2
    add_journey_step("Photo")
    expect(page).to have_css("[data-testid='journey-line'] [role='treeitem'][aria-label^='Photo']")
    expect(tops).to eq(before)
  end
end
