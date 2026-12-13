# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-14 (rappel automatique au visiteur la veille : visite préparée à l'écran, VisitReminderJob
# puis NotificationDeliveryJob exécutés, e-mail REÇU lu : objet, hôte, QR d'arrivée décodé et valable pour cette
# participation, lien d'annulation suivi jusqu'à son effet ; aucun second rappel), REC-09 (alerte à l'hôte : arrivée au
# kiosque avec le QR, OverstayAlertJob puis NotificationDeliveryJob exécutés, e-mail REÇU par l'hôte, objet sans nom,
# fin prévue ; aucune alerte pour un visiteur sans rendez-vous). Revue cdc_vague2_notif du 13/11 (MEDIUM).
RSpec.describe "Parcours : rappel de la veille et alerte de dépassement reçus (VIS-14, REC-09)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "internal", version: 1, active: true, title_i18n: { "fr" => "Règlement de la maison" })
    end
    ActionMailer::Base.deliveries.clear
  end

  def run_queued(class_name)
    SolidQueue::Job.where(class_name: class_name, finished_at: nil).order(:id).each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
  end

  def received(to) = ActionMailer::Base.deliveries.select { |mail| mail.to == [ to ] }

  def decode_qr(png)
    page.driver.with_playwright_page do |pw|
      blank = pw.context.new_page
      blank.add_script_tag(path: Rails.root.join("node_modules/qr-scanner/qr-scanner.legacy.min.js").to_s)
      data = blank.evaluate("(src) => QrScanner.scanImage(src, { returnDetailedScanResult: true }).then((r) => r.data)",
                            arg: "data:image/png;base64,#{Base64.strict_encode64(png)}")
      blank.close
      data
    end
  end

  # Pré-annonce à l'écran par la réception (Marie Curie chez David Favre), invitation livrée puis écartée.
  def book_on_screen(day:, time:)
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    fill_in "Date", with: day.iso8601
    fill_in "Heure (Europe/Zurich)", with: time
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre"
    within("[data-testid='visitors']") do
      find("input[aria-label='Prénom']").fill_in(with: "Marie")
      find("input[aria-label='Nom']").fill_in(with: "Curie")
      find("input[aria-label='E-mail']").fill_in(with: "marie@radium.example")
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Marie Curie")
    run_queued("NotificationDeliveryJob")
    ActionMailer::Base.deliveries.clear
    with_tenant(acme) { VisitVisitor.sole }
  end

  it "envoie la veille un rappel reçu par le visiteur : QR valable, lien d'annulation suivi, une seule fois" do
    tomorrow = zone.today + 1
    participation = book_on_screen(day: tomorrow, time: "10:30")
    with_tenant(acme) { Visit.update_all(created_at: 2.days.ago) } # rubocop:disable Rails/SkipsModelValidations -- préparée avant aujourd'hui
    evening = zone.now.change(hour: 18)
    VisitReminderJob.perform_now(now: evening)
    run_queued("NotificationDeliveryJob")

    mail = received("marie@radium.example").sole
    expect(mail.subject).to include("Acme SA").and include(I18n.l(tomorrow, format: :long, locale: :fr))
    expect(mail.text_part.decoded).to include("Bonjour Marie Curie,", "David Favre vous attend demain", "10h30")
    token = decode_qr(mail.attachments.find { |a| a.filename == "qr.png" }.decoded)
    expect(token).not_to include("Curie")
    expect(QrToken.verify!(token, :arrival).public_id).to eq(participation.public_id)

    VisitReminderJob.perform_now(now: evening + 15.minutes) # passe suivante : rien de plus
    run_queued("NotificationDeliveryJob")
    expect(received("marie@radium.example").size).to eq(1)

    cancel = mail.text_part.decoded.scan(%r{https?://\S+/visit/[^\s)]+}).last
    Capybara.reset_session!
    visit URI(cancel).request_uri
    check "Je confirme ne pas pouvoir venir"
    click_button "Annuler ma venue"
    expect(page).to have_css("[data-testid='cancelled']")
    expect(with_tenant(acme) { participation.reload.status }).to eq("cancelled")
  end

  it "prévient l'hôte par un e-mail reçu quand son visiteur arrivé au kiosque n'est pas sorti à l'heure prévue" do
    participation = book_on_screen(day: zone.today, time: "11:00") # fin prévue 12h00, marge 30 min
    token = with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") } # celui du QR de l'invitation (décodé ailleurs)
    Capybara.reset_session!
    activate_kiosk(create(:kiosk, site: site))
    click_button "J'ai un rendez-vous"
    present_qr(token)
    confirm_identity!
    read_policy_to_end
    sign_on_pad
    click_button "J'ai lu et j'accepte"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre")
    run_queued("NotificationDeliveryJob")
    ActionMailer::Base.deliveries.clear # avis d'arrivée (NOT-01), prouvé ailleurs

    end_at = zone.now.change(hour: 12)
    OverstayAlertJob.perform_now(now: end_at + 29.minutes)
    OverstayAlertJob.perform_now(now: end_at + 30.minutes)
    OverstayAlertJob.perform_now(now: end_at + 35.minutes) # une seule alerte par passage
    run_queued("NotificationDeliveryJob")

    host_email = with_tenant(acme) { participation.visit.host_user.email }
    mail = received(host_email).sole
    expect(mail.subject).not_to include("Curie", "Marie")
    expect(mail.text_part.decoded).to include("Marie Curie", "Acme — siège", "12h00")
  end

  it "ne prévient pas l'hôte d'un visiteur arrivé sans rendez-vous au kiosque, même trois heures après" do
    with_tenant(acme) { Policy.update_all(active: false) } # rubocop:disable Rails/SkipsModelValidations
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Lise"
    fill_in "Nom", with: "Meitner"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre")
    run_queued("NotificationDeliveryJob")
    ActionMailer::Base.deliveries.clear

    OverstayAlertJob.perform_now(now: 3.hours.from_now)
    run_queued("NotificationDeliveryJob")
    expect(ActionMailer::Base.deliveries).to be_empty
    expect(with_tenant(acme) { CheckIn.sole.overstay_alerted_at }).to be_nil
  end
end
