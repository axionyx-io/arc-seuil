# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-15 : l'administrateur copie les textes d'un site vers un autre (aperçu, puis copie) et
# duplique un type de visiteur en modèle de parcours, depuis les écrans du site et du type ; vérifié au kiosque cible.
RSpec.describe "Copie de réglages et modèles de parcours (ADM-15)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:geneve) { create(:site, name: "Acme — Genève", tenants: [ acme ]) }
  let!(:lausanne) { create(:site, name: "Acme — Lausanne", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    geneve.site_tenant_for(acme).update_settings!("texts" => { "waiting_area" => { "fr" => "Salon du 1er étage" } })
  end

  it "copie les textes d'un site vers un autre après aperçu" do
    sign_in_through_ui("b.keller")
    click_link "Sites"
    click_link "Acme — Genève"
    within("[data-testid='site-copy']") do
      select "Acme — Lausanne", from: "Site de destination"
      check "Textes (accueil, fin, lieu d'attente, consignes)"
      click_button "Voir ce qui changera"
      expect(page).to have_css("[data-testid='copy-changes']", text: "Textes (accueil, fin, lieu d'attente, consignes)")
      click_button "Copier"
      expect(page).to have_content("Réglages copiés (1).")
    end
    expect(lausanne.site_tenant_for(acme).reload.site_settings.text("waiting_area", :fr)).to eq("Salon du 1er étage")
  end

  it "duplique un type de visiteur et ouvre le nouveau type" do
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link "Intervenant" }
    within("[data-testid='duplicate']") do
      fill_in_advanced "Identifiant interne du nouveau type (minuscules, chiffres, « _ »)", with: "electricien"
      fill_in "Nom du nouveau type (FR)", with: "Électricien"
      click_button "Dupliquer"
    end
    expect(page).to have_css("[data-testid='visitor-type-edit'] h1", text: "Électricien")
    # V2-14 : le parcours copié est le brouillon de parcours, plus la colonne flow.
    copied = with_tenant(acme) { JourneyVersion.steps_of(JourneyVersion.draft_for(VisitorType.find_by!(key: "electricien")).document) }
    expect(copied).to eq(%w[identity host form policy tasks summary])
  end

  def theme_geneva!
    source = geneve.site_tenant_for(acme)
    source.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue chez Acme Genève" } }, "colors" => { "primary" => "#7a1f3d" },
                            "expected_only" => true)
    source.logo.attach(io: StringIO.new(%(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 4"><rect width="4" height="4"/></svg>)),
                       filename: "logo.svg", content_type: "image/svg+xml")
  end

  def copy_geneva_to_lausanne
    sign_in_through_ui("b.keller")
    click_link "Sites"
    click_link "Acme — Genève"
    within("[data-testid='site-copy']") do
      select "Acme — Lausanne", from: "Site de destination"
      check "Textes (accueil, fin, lieu d'attente, consignes)"
      check "Couleurs"
      check "Logo et fond"
      check "Kiosque : « visiteurs attendus uniquement » et pointage des employés"
      click_button "Voir ce qui changera"
      %w[Couleurs Logo].each { |label| expect(page).to have_css("[data-testid='copy-changes']", text: label) }
      click_button "Copier"
      expect(page).to have_content("Réglages copiés (4).")
    end
  end

  it "copie accueil, couleur, logo et mode du kiosque ; la tablette du site cible les montre (couleur et logo après publication)" do
    theme_geneva!
    code = create(:kiosk, site: lausanne, name: "Tablette Lausanne").issue_activation_code!
    copy_geneva_to_lausanne

    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"
    expect(page).to have_css("[data-testid='welcome']")
    # Décisions Axionyx du 02/12 23h46 et du 03/12 03h52 (V2-18) : couleur, logo et texte d'accueil copiés vont au
    # BROUILLON du site cible ; la tablette garde ce qui est en service (version n°1 figée avant la copie : pas de logo,
    # texte d'avant ; parts « appearance » et « texts ») jusqu'à la publication.
    expect(page).to have_no_content("Bienvenue chez Acme Genève")
    expect(page).to have_no_css("img[data-testid='logo']")
    primary = -> { page.evaluate_script("document.querySelector('[data-testid=kiosk-screen]').style.getPropertyValue('--primary')") }
    expect(primary.call).to eq("#123456")
    expect(page).to have_button("J'ai un rendez-vous").and have_no_button("Je n'ai pas de rendez-vous")
    with_tenant(acme) { KioskPublication.publish!(lausanne.site_tenant_for(acme), author: nil) }
    refresh
    expect(page).to have_css("[data-testid='welcome']", text: "Bienvenue chez Acme Genève")
    expect(primary.call).to eq("#7a1f3d")
    expect(page).to have_css("img[data-testid='logo']")
  end

  # Visiteur sans rendez-vous au kiosque du site, jusqu'au choix de l'hôte ; attend l'état avant chaque geste
  # (fragilité vue sur VIS-06) : saisie prise, bouton actif, hôte proposé.
  def walk_in_as_visitor(site)
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Léa"
    fill_in "Nom", with: "Monteuse"
    expect(page).to have_field("Nom", with: "Monteuse").and have_button("Continuer", disabled: false)
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    expect(page).to have_button("David Favre", disabled: false)
    click_button "David Favre"
  end

  it "applique un modèle à un type existant après aperçu, depuis la fiche du type" do
    with_tenant(acme) { VisitorType.find_by!(key: "contractor").update!(questionnaire: true) }
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link "Visiteur" }
    within("[data-testid='apply-template']") do
      select "Intervenant", from: "Modèle"
      click_button "Voir ce qui changera"
      expect(page).to have_no_content("Modifications enregistrées.") # un aperçu n'écrit rien
      expect(page).to have_css("[data-testid='template-changes']", text: "Questionnaire de pré-visite")
        .and have_css("[data-testid='template-changes']", text: "Parcours (écrans et ordre)")
      click_button "Appliquer le modèle"
    end
    expect(page).to have_content("Modifications enregistrées.")
    expect(with_tenant(acme) { VisitorType.find_by!(key: "visitor").questionnaire }).to be(true)

    # V2-18 : enregistrer n'est pas publier ; la tablette suit le nouveau parcours après la publication.
    KioskPublication.publish!(geneve.site_tenant_for(acme), author: nil)

    # Effet au kiosque : le visiteur sans rendez-vous suit désormais le parcours de l'intervenant (tâches à confirmer).
    walk_in_as_visitor(geneve)
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='tasks']")
    expect(page).to have_css("[data-testid='tasks']", text: "consignes de sécurité")
  end

  def present_at_lausanne(arrived)
    with_tenant(acme) do
      visit = create(:visit, site: lausanne, status: "arrived", scheduled_at: arrived)
      visitor = create(:visitor)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: lausanne, arrived_at: arrived)
    end
  end

  # PLAN l.101 « réglages de départ automatique » (LOW de TROUS_LOT4 l.16) : de l'écran à l'effet. L'heure de Genève
  # est copiée sur Lausanne (bâtiment géré par Acme), puis la tâche du soir fait partir un présent de Lausanne à
  # cette heure-là.
  it "copie l'heure du départ automatique à l'écran, puis la tâche du soir fait partir les présents à cette heure" do
    geneve.update!(auto_checkout_at: "18:30")
    lausanne.update!(auto_checkout_at: "20:00")
    zone = ActiveSupport::TimeZone[lausanne.time_zone]
    day = zone.now.to_date - 1
    arrived = zone.local(day.year, day.month, day.day, 14)
    check_in = present_at_lausanne(arrived)
    sign_in_through_ui("b.keller")
    click_link "Sites"
    click_link "Acme — Genève"
    within("[data-testid='site-copy']") do
      select "Acme — Lausanne", from: "Site de destination"
      check "Heure du départ automatique (bâtiment géré par votre entité)"
      click_button "Voir ce qui changera"
      expect(page).to have_css("[data-testid='copy-changes']", text: "Heure du départ automatique")
      click_button "Copier"
      expect(page).to have_content("Réglages copiés (1).")
    end
    AutoCheckoutJob.perform_now(now: zone.local(day.year, day.month, day.day, 18, 35))
    expect(with_tenant(acme) { check_in.reload.left_at }).to eq(zone.local(day.year, day.month, day.day, 18, 30))
  end

  # Revue ceccddb (LOW) : un champ de même clé mais d'un autre type est nommé à l'aperçu, et « Appliquer » n'est pas proposé.
  it "nomme à l'aperçu un champ d'un autre type dans le modèle et ne propose pas l'application" do
    with_tenant(acme) do
      create(:form_field, visitor_type: VisitorType.find_by!(key: "contractor"), key: "vehicule", kind: "text", label_i18n: { "fr" => "Plaque" })
      create(:form_field, visitor_type: VisitorType.find_by!(key: "visitor"), key: "vehicule", kind: "list",
                          options: [ { "value" => "camion", "label_i18n" => { "fr" => "Camion" } } ],
                          label_i18n: { "fr" => "Véhicule" })
    end
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link "Visiteur" }
    within("[data-testid='apply-template']") do
      select "Intervenant", from: "Modèle"
      click_button "Voir ce qui changera"
      expect(page).to have_css("[data-testid='template-conflicts'][role='alert']", text: "Champ « Plaque » : autre type dans le modèle")
      expect(page).to have_no_button("Appliquer le modèle")
    end
    expect(with_tenant(acme) { VisitorType.find_by!(key: "visitor").form_fields.find_by!(key: "vehicule").kind }).to eq("list")
  end
end
