# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-01 (catégorie VIP de la liste de surveillance), SEC-02 (contrôle à chaque pré-annonce et
# arrivée, au kiosque comme au poste ; correspondance stricte ou approchante ; alerte discrète à la sécurité ; rien
# n'est affiché au visiteur). Parcours : saisie par la sécurité, puis pré-annonce ou arrivée réelles, puis alerte vue
# par la sécurité ; l'écran du visiteur est comparé à celui d'un visiteur sans correspondance (contre-épreuve).
RSpec.describe "Parcours : contrôles de la liste de surveillance (SEC-01, SEC-02)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:watchlist_entry, first_name: "Ivan", last_name: "Kessler", company: "Fraude SA", kind: "banned", reason: "Vol de matériel")
    end
  end

  def run_queued(class_name)
    SolidQueue::Job.where(class_name: class_name).find_each { |job| ActiveJob::Base.execute(job.arguments) }
  end

  def open_alerts
    Capybara.reset_session!
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Liste de surveillance" }
  end

  # Arrivée sans rendez-vous au kiosque ; rend le texte du récapitulatif, le prénom et le nom remplacés.
  def kiosk_arrival(first, last)
    Capybara.reset_session! # nouvelle tablette, nouveau jeton d'appareil
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: first
    fill_in "Nom", with: last
    click_button "Continuer"
    fill_in "host-query", with: "Kel"
    click_button "Beat Keller", wait: 30 # recherche d'hôte différée, sous charge
    find("[data-testid='summary']", text: "Beat Keller", wait: 30).text.gsub(first, "‹P›").gsub(last, "‹N›") # attend l'ÉTAT : récapitulatif rendu
  end

  it "contrôle l'arrivée au kiosque sans rien montrer au visiteur, et alerte discrètement la sécurité" do
    neutral = kiosk_arrival("Marie", "Curie")
    flagged = kiosk_arrival("Ivan", "Kessler")
    expect(neutral).to include("Beat Keller") # un vrai récapitulatif, pas un écran vide
    expect(flagged).to eq(neutral) # même récapitulatif, mot pour mot, qu'un visiteur sans correspondance
    expect(page).to have_no_content(/surveillance|alerte|interdit/i)

    open_alerts # la sécurité connectée : destinataire connu de l'e-mail
    ActionMailer::Base.deliveries.clear
    run_queued("WatchlistNotifyJob")
    run_queued("NotificationDeliveryJob")
    security = ActionMailer::Base.deliveries.select { |mail| mail.subject == "Arc Seuil — alerte de sécurité à consulter" }
    # Les seuls watchlist.manage connus : la sécurité et l'administrateur (aussi hôte ici, qui reçoit par ailleurs l'avis
    # d'arrivée habituel, identique pour les deux visiteurs).
    expect(security.map(&:to)).to contain_exactly([ "c.rossi@acme.example" ], [ "b.keller@acme.example" ])
    bodies = security.map { |mail| mail.text_part.body.decoded + mail.html_part.body.decoded }
    expect(bodies).to all(include("aucun nom").and(satisfy { |text| !text.include?("Kessler") && !text.include?("Ivan") }))
    page.refresh
    alert = find("[data-alert-state='open']", text: "Ivan Kessler", wait: 30)
    expect(alert).to have_text("Interdit").and have_text("arrivée").and have_text("Correspond exactement à « Ivan Kessler »")
  end

  it "contrôle l'arrivée marquée au poste d'accueil, sans rien en montrer à la réception" do
    with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: Time.current, host_user: create(:user, name: "Paul Langevin"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Ivan", last_name: "Kessler"))
    end
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" }
    within(find("[data-testid='registry-rows'] tr", text: "Ivan Kessler")) { click_button "Enregistrer l'arrivée" }
    expect(page).to have_css("[data-testid='registry-rows'] tr", text: "Arrivée")
    expect(page).to have_no_content(/surveillance|Correspond|interdit/i)
    expect(with_tenant(acme) { WatchlistAlert.pluck(:trigger, :match_kind) }).to eq([ %w[arrival strict] ])

    open_alerts
    expect(page).to have_css("[data-alert-state='open']", text: "Ivan Kessler", wait: 30)
  end

  it "contrôle la pré-annonce et trouve une correspondance approchante, sans rien montrer à qui pré-annonce" do
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre", wait: 30
    within("[data-testid='visitors']") do
      find("input[aria-label='Prénom']").fill_in(with: "Ivan")
      find("input[aria-label='Nom']").fill_in(with: "Kesler") # une lettre de moins
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Ivan Kesler")
    expect(page).to have_no_content(/surveillance|Ressemble|interdit/i)
    run_queued("WatchlistCheckJob") # le contrôle que la file exécute
    expect(with_tenant(acme) { WatchlistAlert.pluck(:trigger, :match_kind) }).to eq([ %w[visit approximate] ])

    open_alerts
    alert = find("[data-alert-state='open']", text: "Ivan Kesler", wait: 30)
    expect(alert).to have_text("pré-annonce").and have_text(/Ressemble à « Ivan Kessler » \(\d{2} %\)/)
  end

  it "ajoute un VIP à la liste, puis l'alerte à son arrivée porte la catégorie VIP" do
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Liste de surveillance" }
    within("[data-testid='watchlist-form']") do
      fill_in "Prénom", with: "Ada"
      fill_in "Nom", with: "Lovelace"
      select "VIP", from: "Type"
      fill_in "Motif", with: "Accueil par la direction"
      click_button "Enregistrer"
    end
    expect(page).to have_css("[data-entry='Lovelace']", text: "VIP")

    kiosk_arrival("Ada", "Lovelace")
    open_alerts
    alert = find("[data-alert-state='open']", text: "Ada Lovelace", wait: 30)
    expect(alert.find(".tag")).to have_text("VIP")
    expect(with_tenant(acme) { WatchlistAlert.sole.entry_kind }).to eq("vip")
  end
end
