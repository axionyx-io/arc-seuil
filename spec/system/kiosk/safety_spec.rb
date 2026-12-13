# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12 : l'administrateur écrit le texte des consignes, ajoute leur écran au parcours dans le Studio (V2-14),
# le publie et choisit « à la première visite seulement » ; au kiosque, le livreur les lit à sa première visite, plus à la suivante.
# V2 point 15 (reste, 08/12) : les consignes se saisissent dans l'éditeur riche (passage en gras, Ctrl+B) et la tablette
# montre la MÊME mise en forme (HTML de notre rendu serveur, assaini).
RSpec.describe "Consignes de sécurité au kiosque (KIO-12)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.where.not(key: "delivery").destroy_all
      VisitorType.find_by!(key: "delivery").form_fields.find_by!(key: "email").update!(requirement: "required")
    end
  end

  def walk_in
    visit "/kiosk"
    click_button "Je n'ai pas de rendez-vous"
    fill_in "Prénom", with: "Léo"
    fill_in "Nom", with: "Livreur"
    fill_in "E-mail", with: "leo@transports.example"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
  end

  it "règle les consignes dans l'administration, les montre à la première visite et plus à la suivante" do
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link "Livreur" }
    within("[data-testid='safety']") do
      find("[data-testid=rich-safety_text] .ProseMirror").tap(&:click).send_keys([ :control, "b" ], "Gilet jaune", [ :control, "b" ], " obligatoire sur le quai.")
      select "À la première visite seulement", from: "Quand les montrer"
    end
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    open_studio_journey("Livreur")
    choose_station("Hôte")
    add_journey_step("Consignes ou vidéo de sécurité")
    save_and_publish_journey

    activate_kiosk(create(:kiosk, site: site))
    walk_in
    expect(page).to have_css("[data-testid='safety-text']", text: "Gilet jaune obligatoire sur le quai.")
    expect(page).to have_css("[data-testid='safety-text'].kiosk-rich strong", exact_text: "Gilet jaune")
    expect_accessible("kiosque consignes (KIO-12)")
    click_button "J'ai pris connaissance des consignes"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")

    leave_open_check_ins!(acme, site) # il part ; sa visite suivante (un seul passage ouvert, URG-01/REC-05)
    walk_in
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    expect(with_tenant(acme) { CheckIn.order(:id).map { |c| c.safety_viewed_at.present? } }).to eq([ true, false ])
  end
end
