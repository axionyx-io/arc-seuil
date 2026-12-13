# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-03, NOT-07, URG-07 (refonte visuelle 27/11, points 9 et 18). En démonstration, chaque SMS est
# VISIBLE avec son texte complet, son destinataire (masqué) et son heure, présenté comme un message reçu sur téléphone :
# depuis « Envois » (bouton « Voir le SMS », panneau FocusPanel : focus, Échap, retour au bouton) et juste après « Envoyer
# le SMS » à l'évacuation. L'application reste en SMS partout ; une phrase discrète dit « Démo : ce SMS est remis par
# e-mail. ». De l'écran à l'effet : jobs exécutés, e-mail reçu dans la boîte de démonstration. Captures dans
# tmp/recette/captures.
RSpec.describe "Démonstration : aperçu des SMS remis par e-mail", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme ]) }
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

  def capture(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/#{name}.png").to_s, animations: "disabled", fullPage: true) }
  end

  def hold(selector, ms)
    page.driver.with_playwright_page do |playwright|
      box = playwright.locator(selector).bounding_box
      playwright.mouse.move(box["x"] + 20, box["y"] + 20)
      playwright.mouse.down
      sleep ms / 1000.0
      playwright.mouse.up
    end
  end

  # Rappel de la veille remis comme par la file ; rend le texte du SMS, déjà reçu dans la boîte de démonstration.
  def reminder_delivered!
    participation = with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.from_now)
      visitor = create(:visitor, last_name: "Curie", email: "marie@radium.example", phone: "079 123 45 67")
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true)
    end
    with_tenant(acme) do
      Notifier.sms(template: "sms.visit_reminder", to: "079 123 45 67", locale: "fr", visit: participation.visit, params: { visit_visitor: participation })
    end
    run_jobs
    SmsText.render("sms.visit_reminder", { visit_visitor: participation }, locale: "fr").tap do |text|
      expect(ActionMailer::Base.deliveries.sole.text_part.decoded).to include(text)
    end
  end

  # INT-12, NOT-07, §7.5 (tour du CDC du 28/11, lot B) : une seule phrase vraie (copie dans la boîte de démonstration).
  it "Envois : la ligne du SMS dit « copie envoyée à la boîte de démonstration » et « Voir le SMS » ouvre l'aperçu" do
    text = reminder_delivered!
    sign_in_through_ui("b.keller")
    visit "/app#/admin/notifications"
    row = find("tr", text: "Rappel de la veille (SMS)")
    expect(row).to have_text("Copie de démonstration") # statut clair d'un SMS de démo
    expect(row).to have_no_text("Envoyé")
    expect(row).to have_css("[data-testid='sms-demo-note']", text: "Démo : copie envoyée à la boîte de démonstration ;")
      .and have_no_text("Visible ici seulement")
    row.click_button("Voir le SMS")
    preview = find("[data-testid='sms-preview']")
    expect(preview).to have_css("[data-testid='sms-bubble']", text: text)
    expect(preview).to have_text("+41•••67").and have_text("Démo : copie envoyée à la boîte de démonstration ;")
    expect(page.evaluate_script("document.activeElement.dataset.testid")).to eq("sms-preview")
    expect_accessible("envois, aperçu du SMS de démonstration")
    capture("demo-sms-envois-apercu")
    page.send_keys(:escape)
    expect(page).to have_no_css("[data-testid='sms-preview']")
    expect(page.evaluate_script("document.activeElement.textContent.trim()")).to eq("Voir le SMS")
  end

  it "Urgence : après « Envoyer le SMS », l'aperçu du SMS envoyé (texte, destinataires, heure, remise par e-mail)" do
    with_tenant(acme) do
      visit = create(:visit, site: hall)
      visitor = create(:visitor, last_name: "Curie", email: "marie@radium.example", phone: "079 123 45 67")
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true)
      create(:check_in, visit: visit, site: hall, visitor: visitor)
    end
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Urgence" }
    uncheck "Exercice (pas une alarme réelle)"
    hold("[data-testid='trigger'] [data-testid='hold-button']", 1800)
    expect(page).to have_css("[data-testid='banner-real']")
    expect(page).to have_css("[data-testid='sms-demo-note']", text: "Démo : ce SMS est remis par e-mail.")
    hold("[data-testid='evacuation-sms'] [data-testid='hold-button']", 1800)
    expect(page).to have_css("[data-testid='sms-result']", text: "Destinataires de cet envoi : 1")
    run_jobs
    expect(page).to have_css("[data-testid='sms-sent']", text: "destinataires : 1") # relu en 5 s au plus
    preview = find("[data-testid='sms-sent-preview']")
    expect(preview).to have_css("[data-testid='sms-bubble']", text: "ÉVACUATION en cours : Hall commun")
    expect(preview).to have_css("[data-testid='sms-preview-note']", text: "Démo : ce SMS est remis par e-mail.")
    expect(preview).to have_text("1 destinataire")
    expect(ActionMailer::Base.deliveries.sole.text_part.decoded).to include("ÉVACUATION en cours : Hall commun")
    expect_accessible("urgence, aperçu du SMS d'évacuation de démonstration")
    capture("demo-sms-evacuation-apercu")
  end
end
