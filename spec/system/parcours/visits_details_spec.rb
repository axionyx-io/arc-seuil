# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-01 (heure, durée, site, type, motif), VIS-06 (récurrences quotidienne et mensuelle), VIS-07
# (import Excel), VIS-09 (onglets « en cours » et « passées » de l'hôte), VIS-10 (carnet global en lecture pour la
# réception ; recherche par nom et par hôte), VIS-11 (tâches de l'intervenant confirmées par lien). Parcours de
# l'écran à l'effet : visite enregistrée telle que saisie, occurrences aux bonnes dates, fiches du carnet intactes,
# écran des tâches sauté au kiosque.
RSpec.describe "Parcours : visites, du formulaire à l'effet (VIS-01, VIS-06, VIS-07, VIS-09, VIS-10, VIS-11)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def new_visit_for_favre(on:)
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    fill_in "Date", with: on.iso8601
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre"
    within("[data-testid='visitors']") { find("input[aria-label='Nom']").fill_in(with: "Curie") }
  end

  def local_dates
    with_tenant(acme) { Visit.order(:scheduled_at).map { |visit| visit.scheduled_at.in_time_zone(visit.site.zone).to_date } }
  end

  it "enregistre l'heure, la durée, le site, le type et le motif saisis, l'heure dans le fuseau du site choisi" do
    create(:site, name: "Acme — Londres", time_zone: "Europe/London", tenants: [ acme ])
    day = Date.current + 3
    new_visit_for_favre(on: day)
    select "Acme — Londres", from: "Site"
    expect(page).to have_field("Heure (Europe/London)")
    select "Intervenant", from: "Type de visite"
    fill_in "Heure (Europe/London)", with: "14:30"
    fill_in "Durée (minutes)", with: "90"
    fill_in "Motif", with: "Maintenance de la climatisation"
    click_button "Enregistrer la visite"
    within("[data-testid='visits']") { expect(page).to have_content("Acme — Londres") }
    visit = with_tenant(acme) { Visit.includes(:site, :visitor_type).sole }
    expect([ visit.site.name, visit.visitor_type.key, visit.duration_min, visit.purpose ])
      .to eq([ "Acme — Londres", "contractor", 90, "Maintenance de la climatisation" ])
    expect(visit.scheduled_at).to eq(Time.find_zone("Europe/London").local(day.year, day.month, day.day, 14, 30))
  end

  it "crée une visite quotidienne en jours ouvrés seulement jusqu'à la date de fin comprise" do
    # Un lundi à venir : la première visite garde la date choisie (RFC 5545, DTSTART compte même hors BYDAY) ; partir
    # d'un lendemain samedi ou dimanche rendait ce test rouge chaque vendredi et samedi (13/11, lot 4).
    start = Date.current.next_occurring(:monday)
    new_visit_for_favre(on: start)
    within("[data-testid='recurrence']") do
      select "Chaque jour", from: "Fréquence"
      check "Jours ouvrés seulement"
      fill_in "Jusqu'au (inclus, un an au plus)", with: (start + 9).iso8601
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "David Favre")
    expect(local_dates).to eq((start..start + 9).reject { |day| day.saturday? || day.sunday? })
  end

  it "refuse une série en jours ouvrés qui commencerait un samedi, avec un message dans le formulaire" do
    start = Date.current.next_occurring(:saturday)
    new_visit_for_favre(on: start)
    within("[data-testid='recurrence']") do
      select "Chaque jour", from: "Fréquence"
      check "Jours ouvrés seulement"
      fill_in "Jusqu'au (inclus, un an au plus)", with: (start + 9).iso8601
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='recurrence']", text: "La première visite tombe un week-end")
    expect(with_tenant(acme) { Visit.count }).to eq(0)
  end

  it "crée une visite mensuelle : une occurrence par mois au même quantième, la date de fin comprise" do
    start = Date.current + 1
    new_visit_for_favre(on: start)
    within("[data-testid='recurrence']") do
      select "Chaque mois", from: "Fréquence"
      fill_in "Jusqu'au (inclus, un an au plus)", with: (start >> 2).iso8601
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "David Favre")
    expect(local_dates).to eq([ start, start >> 1, start >> 2 ])
  end

  it "importe un fichier Excel, signale la ligne refusée et crée la visite avec les visiteurs valables" do
    sign_in_through_ui("a.martin")
    visit "/app#/visits/new"
    select "Groupe", from: "Type de visite"
    attach_file "Importer une liste (CSV ou Excel, 500 lignes au plus)", Rails.root.join("spec/fixtures/files/groupe.xlsx")
    expect(page).to have_css("[data-testid='import-message']", text: "Visiteurs importés : 2.")
    expect(page).to have_css("[data-testid='import-errors']", text: "Ligne 4")
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Irène Joliot")
    stored = with_tenant(acme) { Visit.sole.visitors.order(:id).map { |v| [ v.first_name, v.last_name, v.company ] } }
    expect(stored).to eq([ [ "Irène", "Joliot", "Radium SA" ], [ "Frédéric", "Joliot", "Radium SA" ] ])
  end

  it "montre à l'hôte ses visites en cours et ses visites passées, jamais celles d'un autre hôte" do
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    with_tenant(acme) do
      favre = User.find_by!(login: "d.favre")
      other = create(:user, name: "Paul Langevin")
      [ [ "Curie", "arrived", 1.hour.ago, favre ], [ "Meitner", "left", 2.days.ago, favre ],
        [ "Hahn", "expected", 3.days.ago, favre ], [ "Langevin", "expected", 1.day.from_now, favre ],
        [ "Bohr", "arrived", 1.hour.ago, other ], [ "Fermi", "left", 2.days.ago, other ] ].each do |name, status, at, host|
        visit = create(:visit, site: site, host_user: host, status: status, scheduled_at: at)
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Dr", last_name: name))
      end
    end
    within("nav.sidebar") { click_link "Visites" }
    click_button "En cours"
    within("[data-testid='visits']") { expect(page).to have_content("Dr Curie").and have_content("Arrivée") }
    expect(find("[data-testid='visits']")).to have_no_content("Bohr").and have_no_content("Meitner").and have_no_content("Langevin")
    click_button "Passées"
    within("[data-testid='visits']") { expect(page).to have_content("Dr Meitner").and have_content("Dr Hahn") }
    expect(find("[data-testid='visits']")).to have_no_content("Fermi").and have_no_content("Curie").and have_no_content("Langevin")
  end

  describe "carnet d'un hôte (VIS-10)" do
    let!(:langevin) { with_tenant(acme) { create(:user, name: "Paul Langevin") } }
    let!(:curie) { with_tenant(acme) { create(:visitor, owner_user: langevin, first_name: "Marie", last_name: "Curie", email: "marie@radium.example") } }

    before do
      with_tenant(acme) do
        create(:visitor, owner_user: nil, first_name: "Ève", last_name: "Curie")
        hosted = create(:visit, site: site, host_user: langevin)
        create(:visit_visitor, visit: hosted, visitor: create(:visitor, owner_user: nil, first_name: "Lise", last_name: "Meitner"))
        other = create(:visit, site: site, host_user: create(:user, name: "Enrico Fermi"))
        create(:visit_visitor, visit: other, visitor: create(:visitor, owner_user: nil, first_name: "Otto", last_name: "Hahn"))
      end
    end

    it "donne à la réception le carnet personnel des hôtes en lecture : réutilisé tel quel, jamais modifié" do
      sign_in_through_ui("a.martin")
      within("nav.sidebar") { click_link "Carnet d'adresses" }
      fill_in "Nom ou entreprise", with: "Curie"
      click_button "Rechercher"
      within("[data-visitor='#{curie.public_id}']") do
        expect(page).to have_content("Personnel (Paul Langevin)")
        expect(all("button").map(&:text)).to eq([ "Réutiliser" ]) # aucune action de modification
        click_button "Réutiliser"
      end
      # Le formulaire se remplit après le clic : une assertion qui attend la valeur (find n'attend que le champ).
      expect(page).to have_css("input[aria-label='Nom']") { |input| input.value == "Curie" }
      expect(find("input[aria-label='E-mail']")).to be_readonly # fiche réutilisée en lecture seule
      fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
      click_button "David Favre"
      click_button "Enregistrer la visite"
      expect(page).to have_css("[data-testid='visits']", text: "Marie Curie")
      with_tenant(acme) do
        expect(Visit.where(host_user: User.find_by!(login: "d.favre")).sole.visitors).to eq([ curie ]) # la fiche même, pas une copie
        expect(curie.reload.slice(:owner_user_id, :email)).to eq("owner_user_id" => langevin.id, "email" => "marie@radium.example")
      end
    end

    it "cherche par nom, puis par hôte : les visiteurs de ses visites et de son carnet, pas ceux d'un autre hôte" do
      sign_in_through_ui("a.martin")
      within("nav.sidebar") { click_link "Carnet d'adresses" }
      fill_in "Nom ou entreprise", with: "Meitner"
      click_button "Rechercher"
      within("[data-testid='visitors']") { expect(page).to have_content("Lise Meitner").and have_no_content("Curie") }
      fill_in "Nom ou entreprise", with: ""
      fill_in "Hôte", with: "Langevin"
      click_button "Rechercher"
      within("[data-testid='visitors']") do
        expect(page).to have_content("Marie Curie").and have_content("Lise Meitner")
        expect(page).to have_no_content("Otto Hahn").and have_no_content("Ève Curie")
      end
    end
  end

  it "fait confirmer à l'intervenant ses tâches par le lien de l'invitation ; la tablette ne les redemande pas" do
    invited = with_tenant(acme) do
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
      visit = create(:visit, site: site, visitor_type: VisitorType.find_by!(key: "contractor"), scheduled_at: Time.current,
                             host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Léa", last_name: "Monteuse"))
    end
    token = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: "sign").last }
    visit "/visit/#{token}"
    within("[data-testid='guest-tasks']") do
      expect(page).to have_button("Je confirme", disabled: true)
      all("input[type='checkbox']").each(&:click)
      click_button "Je confirme"
    end
    expect(page).to have_css("[data-testid='tasks-done']")
    expect(with_tenant(acme) { Task.pluck(:confirmed_via) }).to eq(%w[link link])

    activate_kiosk(create(:kiosk, site: site))
    click_button "J'ai un rendez-vous"
    present_qr(with_tenant(acme) { QrToken.arrival(invited, origin: "invitation") })
    confirm_identity!
    expect(page).to have_css("[data-testid='summary']", text: "David Favre")
    expect(page).to have_no_css("[data-testid='tasks']")
    expect(with_tenant(acme) { [ CheckIn.count, Task.pluck(:confirmed_via) ] }).to eq([ 1, %w[link link] ])
  end
end
