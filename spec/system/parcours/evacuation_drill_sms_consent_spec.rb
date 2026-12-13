# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-04 (mode exercice), URG-07 (SMS d'évacuation), NOT-07 (accord SMS donné par le visiteur),
# VIS-05 (lien du visiteur). Contrôle d'Axionyx du 28/11 (lot C, c2) : prouver de bout en bout, par les gestes de la démo,
# OÙ l'accord SMS se donne et que le SMS d'un EXERCICE commence par « EXERCICE (pas une alerte réelle) ». Le parcours
# sans rendez-vous du jeu neutre ne propose pas l'accord (il ne l'offre que pour un type qui remet le Wi-Fi ET demande le
# téléphone) : l'accord se donne par le LIEN DU VISITEUR « Lien de l'accord SMS » (fiche de visite › Liens du visiteur ›
# Ouvrir le lien › confirmation, ou le lien de l'e-mail d'invitation). Puis arrivée au registre, exercice, envoi des SMS pendant
# l'exercice, et dans « Envois » la copie de démonstration du SMS. Démonstration : SMS remis par e-mail (demo_email).
RSpec.describe "Parcours : accord SMS par le lien du visiteur, puis SMS d'un exercice", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:hall) { create(:site, name: "Siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:jobs) { %w[SmsDeliveryJob NotificationDeliveryJob DemoSmsRelayJob EvacuationSmsJob] }

  before do
    map_groups!(acme)
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    Seuil::Demo.reset!
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("demo_email")
    allow(DemoSms).to receive(:settings).and_return({ allowlist: [], daily_max: 30, url: "", token: "", mailbox: "sms-demo@demo.invalid" })
  end

  after do
    Seuil::Demo.reset!
    SolidQueue::Job.where(class_name: jobs).delete_all
  end

  def run_jobs
    5.times do
      pending = SolidQueue::Job.where(class_name: jobs, finished_at: nil).order(:id).to_a
      break if pending.empty?

      pending.each { |job| job.update!(finished_at: Time.current) && ActiveJob::Base.execute(job.arguments) }
    end
  end

  def hold(selector, ms = 1800)
    page.driver.with_playwright_page do |playwright|
      box = playwright.locator(selector).bounding_box
      playwright.mouse.move(box["x"] + 20, box["y"] + 20)
      playwright.mouse.down
      sleep ms / 1000.0
      playwright.mouse.up
    end
  end

  it "accord SMS donné sur le lien du visiteur → arrivée → exercice → SMS « EXERCICE (pas une alerte réelle) » dans Envois" do
    record = with_tenant(acme) do
      create(:visit, site: hall, visitor_type: VisitorType.install_defaults!.first, scheduled_at: 1.hour.from_now).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Claire", last_name: "Exemple", email: "claire@visiteurs.example"))
      end
    end
    sign_in_through_ui("b.keller")
    expect(page).to have_css("[data-testid='signed-in']")

    # 1. Accord SMS : fiche de visite › Liens du visiteur › « Lien de l'accord SMS » › Ouvrir le lien, puis la
    # confirmation qui nomme le visiteur (f54cfe35, décision d'Axionyx du 28/11 19h41 : rien ne s'ouvre avant elle).
    visit "/app#/visits/#{record.public_id}"
    within("[data-testid='visitor-links'] [data-purpose='sms']") do
      expect(page).to have_content("Lien de l'accord SMS")
      click_button "Ouvrir le lien"
    end
    confirm = find("[data-testid='visitor-link-open-confirm']")
    expect(confirm).to have_content("Claire Exemple")
    guest = window_opened_by { within(confirm) { click_button "Ouvrir et agir en son nom" } }
    within_window(guest) do
      fill_in "sms-phone", with: "079 123 45 67"
      find("[data-testid='sms-accept']").click
      expect(page).to have_css("[data-testid='sms-saved']")
    end
    expect(with_tenant(acme) { record.visit_visitors.first.reload.sms_opt_in }).to be(true)

    # 2. Arrivée au registre.
    within("nav.sidebar") { click_link "Registre" }
    within(find("[data-testid='registry-rows'] tr", text: "Claire Exemple")) { click_button "Enregistrer l'arrivée" }
    expect(page).to have_css("[data-testid='registry-rows'] tr", text: "Arrivée")

    # 3. Exercice, puis envoi pendant l'exercice (choix explicite).
    within("nav.sidebar") { click_link "Urgence" }
    expect(page).to have_checked_field("Exercice (pas une alarme réelle)")
    hold("[data-testid='trigger'] [data-testid='hold-button']")
    expect(page).to have_css("[data-testid='banner-drill']")
    check "sms_drill"
    hold("[data-testid='evacuation-sms'] [data-testid='hold-button']")
    expect(page).to have_css("[data-testid='sms-result']", text: "Destinataires de cet envoi : 1")
    run_jobs
    expect(page).to have_css("[data-testid='sms-sent']", text: "destinataires : 1")

    # 4. Envois : la copie de démonstration du SMS commence par « EXERCICE (pas une alerte réelle) ».
    visit "/app#/admin/notifications"
    row = find("tr", text: "Alerte d'évacuation (SMS)")
    row.click_button("Voir le SMS")
    bubble = find("[data-testid='sms-preview'] [data-testid='sms-bubble']")
    expect(bubble.text).to start_with("EXERCICE (pas une alerte réelle)")
    expect(ActionMailer::Base.deliveries.map { |m| m.text_part.decoded }.join).to include("EXERCICE (pas une alerte réelle). Évacuation : Siège")
    # Journal : la demande puis « SMS d'évacuation envoyés » (1), jamais pour 0.
    actions = with_tenant(acme) { AuditEvent.where("action LIKE 'evacuation.sms%'").order(:id).pluck(:action) }
    expect(actions).to eq(%w[evacuation.sms_sent evacuation.sms_delivered])
  end
end
