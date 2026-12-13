# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04 (définir un type de visiteur avec son parcours), ADM-05 (champs optionnels et champs
# personnalisés texte, oui/non, date), ADM-07 (règlements interne et confidentialité, durée de validité de la signature
# en jours). Parcours de bout en bout : réglage dans l'administration, puis effet au kiosque (écrans proposés, champs
# rendus et facultatifs, règlements présentés, échéance de la signature).
RSpec.describe "Parcours : types, champs et règlements, jusqu'au kiosque (ADM-04, ADM-05, ADM-07)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def add_field(key, label, kind)
    within("[data-testid='new-field']") do
      fill_in_advanced "Identifiant interne (proposé d'après le nom ; minuscules, chiffres, « _ »)", with: key
      fill_in "Libellé (FR)", with: label
      select kind, from: "Type de champ"
      select "Optionnel", from: "Exigence"
      click_button "Ajouter le champ"
    end
    within("[data-testid='form-fields']") { expect(page).to have_content(label) }
  end

  def start_unannounced(type)
    click_button "Je n'ai pas de rendez-vous"
    click_button type
    fill_in "Prénom", with: "Lise"
    fill_in "Nom", with: "Meitner"
    click_button "Continuer"
    fill_in "host-query", with: "Kel"
    click_button "Beat Keller"
  end

  it "crée le type « Stagiaire » avec des champs facultatifs texte, case et date, que le kiosque propose sans les imposer" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Types de visiteurs" }
    fill_in "Nom du type", with: "Stagiaire"
    fill_in_advanced "Identifiant interne (proposé d'après le nom ; minuscules, chiffres, « _ »)", with: "stagiaire"
    click_button "Créer le type"
    expect(page).to have_css("[data-testid='visitor-type-edit']")
    within("nav.sidebar") { click_link "Types de visiteurs" }
    within("[data-testid='visitor-types'] tr", text: "Stagiaire") do
      expect(page).to have_content("Formulaire") # parcours par défaut d'un nouveau type : identité, hôte, formulaire…
      click_link "Stagiaire"
    end
    expect(page).to have_css("[data-testid='visitor-type-edit']")
    add_field("ecole", "École", "Texte")
    add_field("vehicule", "Véhicule sur site", "Case à cocher")
    add_field("fin_stage", "Fin du stage", "Date")
    # Assemblage V2 (lot 3 + E6) : le 1er enregistrement a figé la version n°1 ; un type créé ensuite attend « Publier ».
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }

    activate_kiosk(create(:kiosk, site: site))
    start_unannounced("Stagiaire")
    expect(page).to have_field("École", type: "text")
    expect(page).to have_field("Véhicule sur site", type: "checkbox")
    expect(page).to have_field("Fin du stage", type: "date")
    fill_in "École", with: "HEIG-VD"
    click_button "Continuer" # les autres champs, facultatifs, restent vides
    expect(page).to have_css("[data-testid='summary']")
    answers = with_tenant(acme) { CheckIn.sole.answers }
    expect(answers).to include("ecole" => "HEIG-VD")
  end

  it "crée les règlements interne et de confidentialité avec leur validité, présentés au kiosque et signés jusqu'à l'échéance" do
    sign_in_through_ui("b.keller")
    { "Règlement interne" => [ "Règles de la maison", 30 ], "Confidentialité" => [ "Vos données", 365 ] }.each do |kind, (title, days)|
      within("nav.sidebar") { click_link "Règlements" }
      click_link "Nouveau règlement"
      select kind, from: "Type"
      fill_in "Titre (FR)", with: title
      # Corps dans l'éditeur riche (V2 point 15), tapé au clavier comme un administrateur.
      find("[data-testid=rich-policy_body] .ProseMirror").click
      find("[data-testid=rich-policy_body] .ProseMirror").send_keys("Texte de #{title.downcase}.")
      fill_in "Validité de la signature (jours)", with: days.to_s
      click_button "Enregistrer"
      expect(page).to have_css("[data-testid='policy-preview']", text: "Texte de #{title.downcase}.")
    end
    # Point 18 de la V2 (lot 3, gel paresseux du 07/12) : ce qui est enregistré à l'écran n'atteint la tablette qu'à « Publier ».
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }

    activate_kiosk(create(:kiosk, site: site))
    start_unannounced("Visiteur")
    expect(page).to have_css("[data-testid='policy-text']", text: "Règles de la maison")
    expect(page).to have_css("[data-testid='policy-text']", text: "Vos données")
    expect(page).to have_css("[data-testid='policy-text']", text: "Texte de règles de la maison.") # le corps saisi, au kiosque
    read_policy_to_end
    sign_on_pad
    click_button "J'ai lu et j'accepte"
    expect(page).to have_css("[data-testid='summary']")
    validity = with_tenant(acme) { Signature.includes(:policy).to_h { |s| [ s.policy.kind, ((s.expires_at - s.signed_at) / 1.day).round ] } }
    expect(validity).to eq("internal" => 30, "privacy" => 365)
  end
end
