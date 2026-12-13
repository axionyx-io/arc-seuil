# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, KIO-05, NOT-01, V2-2 et V2-4 (Axionyx 02/12, vocal 42 : « je suis déjà venu, j'entre mon
# adresse e-mail … c'est tout bon … on continue la suite … il n'y a pas besoin de signer … bienvenue »). Décisions A6, Q2,
# Q3, Q4 et M5 d'Axionyx. iPad paysage et portrait, gestes au doigt.
# - « Je suis déjà venu·e » → e-mail → « Bonjour Madame Exempla » avec « Ce n'est pas moi » → motif → hôte cherché par nom
#   → récapitulatif : arrivée au registre sur la MÊME fiche, hôte prévenu, aucune signature redemandée (signature
#   valable), rien retapé.
# - « Ce n'est pas moi » : retour à l'accueil, aucune arrivée, aucun hôte prévenu.
# - Adresse inconnue : message neutre et bouton vers le parcours sans rendez-vous.
RSpec.describe "V2-2 : je suis déjà venu·e", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:camille) do
    with_tenant(acme) do
      create(:visitor, first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil", email: "camille.exempla@exemple.ch",
                       salutation: "ms")
    end
  end

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      policy = create(:policy, kind: "safety", version: 1, active: true)
      # Type installé « Visiteur » (pas un second type « Visiteur » de la fabrique, qui n'a pas les champs standard).
      visit = create(:visit, site: site, visitor_type: VisitorType.find_by!(key: "visitor"), scheduled_at: 3.days.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: camille, status: "left")
      create(:check_in, visit: visit, visitor: camille, site: site, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
      create(:signature, visitor: camille, policy: policy)
    end
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    with_page { |pw| pw.get_by_role("button", name: text).first.tap_point }
  end

  def identify(email)
    tap_button("Je suis déjà venu·e")
    with_page do |pw|
      pw.locator("#returning-email").tap_point
      pw.keyboard.type(email, delay: 90)
    end
    tap_button("Valider")
  end

  # Point 2 de la fiche V2 : la fiche du contact, e-mail jamais en valeur, phrase de l'accueil, « Ce n'est pas moi ».
  def expect_card!
    expect(page).to have_css("[data-testid='returning-card']")
    expect(page).to have_field("Nom", with: "Exempla")
    expect(page).to have_field("E-mail", with: "")
    expect(page).to have_css("[data-testid='card-hint-email']", text: "c•••@•••.ch")
    expect(page).to have_no_text("camille.exempla")
    expect(page).to have_css("[data-testid='returning-card-review']", text: "vérifiées par l'accueil")
    expect(page).to have_button("Ce n'est pas moi")
  end

  { ipad_landscape: "1024", ipad_portrait: "820" }.each do |driver, width|
    it "reprend la fiche, salue, cherche l'hôte par nom, prévient l'hôte, sans signature ni saisie (#{width} px)", :aggregate_failures do
      driven_by driver
      activate_kiosk(create(:kiosk, site: site))
      identify("camille.exempla@exemple.ch")
      # Point 2 de la fiche V2 (Axionyx : « afficher sa fiche contact plutôt que : C'est bien vous ? ») : une personne seule
      # pour l'adresse voit sa fiche directement ; l'e-mail n'y est jamais en valeur, seulement masqué.
      expect_card!
      page.save_screenshot(Rails.root.join("tmp/recette/captures/v2-point2-fiche-#{width}.png").to_s)
      tap_button("Continuer")
      tap_button("Visiteur")
      expect(page).to have_css("[data-testid='greeting']", text: "Bonjour Madame Exempla")
      expect(page).to have_no_field("Prénom")
      with_page { |pw| pw.locator("#host-query").tap_point }
      with_page { |pw| pw.keyboard.type("Fav", delay: 90) }
      tap_button("David Favre")
      expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
      expect(page).to have_no_css("[data-testid='signature-pad']")
      with_tenant(acme) do
        check_in = CheckIn.order(:id).last
        expect([ check_in.visitor_id, check_in.left_at, check_in.visit.host_user.login ]).to eq([ camille.id, nil, "d.favre" ])
        expect(Visitor.count).to eq(1)
        expect(Signature.count).to eq(1)
        expect(Notification.where(template: "host_mailer.visitor_arrived").count).to eq(1)
      end
    end
  end

  # E-1 (geste d'Axionyx sur 79bea696, Axionyx 07/12 18h53) : jeton « déjà venu » retiré parce que l'identité
  # tapée est celle d'une autre personne (e6-r1) → la salutation vient du passage enregistré, jamais de la fiche du jeton.
  it "identité retapée d'une autre personne : la borne salue le nom tapé, jamais la fiche du jeton", :aggregate_failures do # rubocop:disable RSpec/ExampleLength -- geste entier, du jeton à « Merci »
    driven_by :ipad_landscape
    with_tenant(acme) do
      camille.update!(company: nil) # entreprise rendue obligatoire, absente de la fiche : montrée vide sur la fiche
      VisitorType.find_by!(key: "visitor").form_fields.find_by!(key: "company").update!(requirement: "required")
    end
    activate_kiosk(create(:kiosk, site: site))
    identify("camille.exempla@exemple.ch")
    # Point 2 de la fiche V2 : la fiche est montrée d'office ; une autre personne y tape son identité et son entreprise.
    expect(page).to have_css("[data-testid='returning-card']")
    expect(page).to have_field("Entreprise", with: "")
    { "Prénom" => "Dominique", "Nom" => "Martin", "Entreprise" => "Initech SA" }.each do |label, value|
      fill_in label, with: value
    end
    tap_button("Continuer")
    tap_button("Visiteur")
    with_page { |pw| pw.locator("#host-query").tap_point }
    with_page { |pw| pw.keyboard.type("Fav", delay: 90) }
    tap_button("David Favre")
    # Règlement (dispense de la fiche retirée avec le jeton) : la salutation n'est déjà plus celle de la fiche.
    expect(page).to have_css("[data-testid='signature-pad']")
    expect(page).to have_no_text("Exempla")
    read_policy_to_end
    sign_on_pad
    tap_button("J'ai lu et j'accepte")
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    expect(page).to have_css("[data-testid='greeting']", text: "Bonjour Dominique Martin")
    expect(page).to have_no_text("Exempla")
    with_tenant(acme) do
      expect(CheckIn.where(visitor: camille, left_at: nil)).to be_empty
      expect(camille.reload.full_name).to eq("Camille Exempla")
      expect(AuditEvent.where(action: "kiosk.qr_rejected").count).to eq(1) # E-2 : une seule fois par arrivée
    end
  end

  it "« Ce n'est pas moi » annule : retour à l'accueil, aucune arrivée, aucun hôte prévenu" do
    driven_by :ipad_landscape
    activate_kiosk(create(:kiosk, site: site))
    identify("camille.exempla@exemple.ch")
    tap_button("Ce n'est pas moi")
    expect(page).to have_css("[data-testid='action-choice']")
    with_tenant(acme) do
      expect(CheckIn.where(left_at: nil).count).to eq(0)
      expect(Notification.count).to eq(0)
    end
  end

  it "adresse inconnue : message neutre et bouton vers le parcours sans rendez-vous" do
    driven_by :ipad_portrait
    activate_kiosk(create(:kiosk, site: site))
    identify("personne@exemple.ch")
    expect(page).to have_css("[role='alert']", text: "Adresse non trouvée : continuez comme nouveau visiteur.")
    tap_button("Continuer comme nouveau visiteur")
    expect(page).to have_button("Visiteur")
  end
end
