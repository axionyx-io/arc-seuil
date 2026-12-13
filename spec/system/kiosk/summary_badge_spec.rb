# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo").to_s

# Exigences couvertes : KIO-06, REC-05, REC-07. (ordre d'Axionyx du 28/11, lot C ; relecture du guide illustré) :
# le récapitulatif de la borne disait « Gardez votre badge visible » à un visiteur qui n'avait aucun badge (émis plus tard,
# ou jamais). La consigne de badge est un texte du site à part (« badge_instructions ») ; elle ne s'affiche que si
# l'arrivée porte un badge émis ou prévu (étiquette à imprimer, badge d'accès automatique). Les consignes générales du
# site restent affichées à tous.
RSpec.describe "Kiosque : consigne de badge seulement pour qui a un badge", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:badge_text) { "Gardez votre badge visible pendant toute la visite." }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def site_texts!
    site.site_tenant_for(acme).update_settings!(texts: { "instructions" => { "fr" => "Le vestiaire est à gauche." },
                                                         "badge_instructions" => { "fr" => badge_text } })
  end

  def arrive(type)
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    click_button type
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='summary']")
  end

  it "type sans badge (ni étiquette ni profil d'accès) : consignes générales, aucune phrase de badge" do
    site_texts!
    arrive("Livreur")
    within("[data-testid='summary']") do
      expect(page).to have_content("Le vestiaire est à gauche.")
      expect(page).to have_no_content(badge_text).and have_no_content(/badge/i)
    end
  end

  it "textes du site de la démonstration (db/seeds/demo.rb) : un livreur sans badge ne lit aucune phrase de badge" do
    site.site_tenant_for(acme).update_settings!(texts: Seuil::Seeds::Demo::SITE_TEXTS)
    arrive("Livreur")
    expect(page).to have_css("[data-testid='summary']", text: "Salon d'accueil")
    expect(page).to have_no_css("[data-testid='summary']", text: /badge/i)
  end

  it "type qui imprime une étiquette-badge : la consigne de badge s'affiche" do
    site_texts!
    with_tenant(acme) { VisitorType.find_by!(key: "delivery").update!(print_label: true) }
    arrive("Livreur")
    within("[data-testid='summary']") do
      expect(page).to have_content("Le vestiaire est à gauche.")
      expect(page).to have_css("[data-testid='badge-instructions']", text: badge_text)
    end
  end

  # V2 point 15 (reste, 08/12) : la consigne de badge se saisit dans l'éditeur riche de la fiche du site (passage en gras,
  # Ctrl+B, nom de l'hôte inséré) ; après « Publier », le récapitulatif montre la MÊME mise en forme (HTML de notre rendu
  # serveur, assaini). Le nom tapé par un visiteur sans rendez-vous n'est jamais renvoyé (KIO-09) : sa donnée reste vide.
  it "consigne de badge saisie en gras dans l'administration : la tablette l'affiche mise en forme après « Publier »" do
    site
    with_tenant(acme) { VisitorType.find_by!(key: "delivery").update!(print_label: true) }
    sign_in_through_ui("b.keller")
    click_link "Sites"
    click_link "Acme — siège"
    find("[data-testid=rich-badge_instructions] .ProseMirror").tap(&:click)
                                                             .send_keys([ :control, "b" ], "Badge visible", [ :control, "b" ], " pendant toute la visite.")
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }

    arrive("Livreur")
    within("[data-testid='summary']") do
      expect(page).to have_css("[data-testid='badge-instructions'].kiosk-rich", text: "Badge visible pendant toute la visite.")
      expect(page).to have_css("[data-testid='badge-instructions'] strong", exact_text: "Badge visible")
    end
  end
end
