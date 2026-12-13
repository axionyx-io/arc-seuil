# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04 (recherche de l'hôte à partir de 3 lettres), KIO-06 (récapitulatif : Wi-Fi envoyé),
# KIO-07 (départ sans afficher les autres visiteurs), KIO-09 (l'identification ne trouve que les visiteurs attendus du
# jour de l'entité ; V2-3 : par e-mail exact, plus par nom), KIO-10 (groupe : ni Wi-Fi ni e-mail au visiteur). Parcours au kiosque, au doigt de l'écran à l'effet.
RSpec.describe "Parcours : détails du kiosque (KIO-04, KIO-06, KIO-07, KIO-09, KIO-10)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def expected_visit(tenant, first, last, at:)
    with_tenant(tenant) do
      VisitorType.install_defaults!
      visit = create(:visit, site: site, scheduled_at: at, host_user: create(:user, name: "Hôte #{last}"),
                             visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: first, last_name: last, email: "#{last.downcase}@exemple.ch"))
    end
  end

  def present(first, last, company)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: first, last_name: last, company: company, email: "#{last.downcase}@exemple.ch")
      visit = create(:visit, site: site, status: "arrived")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site)
    end
  end

  # Wi-Fi invité activé sur le site, avec l'adaptateur par défaut documenté (Q2 : phrase du jour envoyée par e-mail).
  def enable_wifi
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Guest",
                        wifi_passphrase: "Phrase-du-Jour-2026", wifi_passphrase_updated_at: Time.current)
  end

  def open_kiosk_for_acme
    activate_kiosk(create(:kiosk, site: site))
    click_button "Acme SA"
  end

  it "ne cherche l'hôte qu'à partir de 3 lettres" do
    open_kiosk_for_acme
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    click_button "Continuer"
    fill_in "host-query", with: "Ke"
    sleep 0.6 # au-delà du délai de saisie (300 ms) : aucune recherche lancée
    expect(page).to have_no_button("Beat Keller")
    fill_in "host-query", with: "Kel"
    expect(page).to have_button("Beat Keller")
  end

  it "annonce au récapitulatif l'accès Wi-Fi envoyé par e-mail au visiteur" do
    enable_wifi
    open_kiosk_for_acme
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    fill_in "E-mail", with: "marie@radium.example"
    click_button "Continuer"
    fill_in "host-query", with: "Kel"
    click_button "Beat Keller"
    expect(page).to have_css("[data-testid='wifi-sent']", text: "Votre accès Wi-Fi vous a été envoyé par e-mail.")
  end

  it "au départ, ne montre que la personne de l'adresse, jamais une liste ni les autres présents (V2-3)" do
    present("Marie", "Curie", "Radium SA")
    present("Lise", "Meitner", "Fission GmbH")
    open_kiosk_for_acme
    click_button "Je quitte le bâtiment"
    identify_by_email("curie@exemple.ch", field: "departure-email")
    within("[data-testid='departure-confirm']") do
      expect(page).to have_text("Marie C. ?") # décision 22h00 : étiquette seule avant « Confirmer mon départ »
      expect(page).to have_no_content("Meitner").and have_no_content("Lise")
    end
  end

  it "ne trouve que le rendez-vous du jour de l'entité, ni celui de demain ni celui de l'autre entité (V2-3)" do
    expected_visit(acme, "Marie", "Curie", at: Time.current)
    expected_visit(acme, "Mario", "Curiel", at: 1.day.from_now)
    expected_visit(globex, "Maria", "Curien", at: Time.current)
    open_kiosk_for_acme
    click_button "J'ai un rendez-vous"
    identify_by_email("curie@exemple.ch")
    expect(page).to have_css("[data-testid='identity-confirm']", text: "Marie C. ?") # décision 22h00 : étiquette seule avant confirmation
    click_button "Ce n'est pas moi"
    click_button "J'ai un rendez-vous"
    identify_by_email("curiel@exemple.ch")
    expect(page).to have_css("[role='alert']", text: "Aucun rendez-vous aujourd'hui")
    fill_in "appointment-email", with: "curien@exemple.ch"
    click_button "Valider"
    expect(page).to have_css("[role='alert']", text: "Aucun rendez-vous aujourd'hui")
  end

  it "enregistre un groupe sans Wi-Fi ni e-mail au visiteur, l'hôte seul étant prévenu" do
    enable_wifi
    open_kiosk_for_acme
    click_button "Je n'ai pas de rendez-vous"
    click_button "Groupe"
    fill_in "Prénom", with: "Lise"
    fill_in "field-last_name", with: "Meitner" # le formulaire de groupe a aussi un « Nom » de groupe
    fill_in "E-mail", with: "lise@fission.example" if page.has_field?("E-mail", wait: 0)
    fill_in "Nombre de participants (vous compris)", with: "12"
    click_button "Continuer"
    fill_in "host-query", with: "Kel"
    click_button "Beat Keller"
    expect(page).to have_css("[data-testid='summary']")
    expect(page).to have_no_css("[data-testid='wifi-sent']").and have_no_css("[data-testid='wifi-screen']")
    recipients = with_tenant(acme) { Notification.pluck(:recipient) }
    expect(recipients).not_to include("lise@fission.example")
    expect(with_tenant(acme) { WifiCredential.count }).to eq(0)
  end
end
