# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-01 (livraisons : enregistrer un colis, prévenir le destinataire, relance si non récupéré),
# de l'écran à l'effet : la réception enregistre un colis avec la photo de l'étiquette, l'e-mail part au destinataire
# (job exécuté, message reçu), la relance part le lendemain (job de relance exécuté), puis le destinataire signe au
# doigt à la remise ; l'administrateur règle le délai de relance du site.
RSpec.describe "Colis à l'accueil (OPT-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def deliver_all
    ActionMailer::Base.deliveries.clear
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).find_each do |job|
      ActiveJob::Base.execute(job.arguments) # comme le ferait le worker
      job.update!(finished_at: Time.current)
    end
    ActionMailer::Base.deliveries.dup
  end

  def draw_signature
    page.driver.with_playwright_page do |playwright|
      box = playwright.locator("[data-testid='signature-pad']").bounding_box
      playwright.mouse.move(box["x"] + 20, box["y"] + 40)
      playwright.mouse.down
      12.times { |i| playwright.mouse.move(box["x"] + 30 + (i * 15), box["y"] + 40 + ((i % 3) * 12), steps: 4) }
      playwright.mouse.up
    end
  end

  it "enregistre un colis avec l'étiquette, prévient puis relance le destinataire, et le remet contre signature" do
    label = Rails.root.join("tmp/etiquette-#{SecureRandom.hex(4)}.jpg")
    File.binwrite(label, Vips::Image.black(2400, 1600).add(128).cast(:uchar).bandjoin([ 90, 60 ]).jpegsave_buffer(Q: 90))
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 1024, height: 768) }
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Colis" }
    fill_in "Destinataire (3 lettres au moins)", with: "Favre"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='parcel-recipient']", text: "David Favre")
    fill_in "Transporteur", with: "DHL"
    fill_in "Référence d'envoi (facultative)", with: "JD014600"
    attach_file "Photo de l'étiquette (facultative)", label
    click_button "Enregistrer et prévenir"
    expect(page).to have_css("[data-testid='parcel-notice']", text: "David Favre est prévenu·e par e-mail")
    within("[data-testid='parcels-awaiting']") { expect(page).to have_content("DHL").and have_link("Étiquette") }
    parcel = with_tenant(acme) { Parcel.sole }
    expect(with_tenant(acme) { parcel.label_photo.attached? }).to be(true)

    mail = deliver_all.sole
    expect(mail.to).to eq([ "d.favre@acme.example" ])
    expect(mail.text_part.decoded).to include("DHL", "Acme — siège")
    expect(mail.text_part.decoded).not_to include("JD014600")

    ParcelReminderJob.perform_now(now: 25.hours.from_now) # la tâche horaire du lendemain
    reminder = deliver_all.sole
    expect(reminder.subject).to eq("Rappel\u00A0: un colis vous attend à l'accueil (Acme — siège)")

    visit "/app#/parcels"
    page.refresh # même adresse : sans rechargement, la liste lue avant la relance resterait affichée (« 0/3 »)
    within("[data-testid='parcels-awaiting']") do
      # Plafond visible sur la ligne du colis (audit neutre du 26/11, simulation démo du 27/11) : « 1/3 », jamais « 1 » seul.
      expect(page).to have_css("[data-testid='parcel-reminders']", text: "1/3")
      click_button "Remettre"
    end
    within("[data-testid='parcel-hand-over']") do
      draw_signature
      click_button "Confirmer la remise"
    end
    expect(page).to have_css("[data-testid='parcel-notice']", text: "Colis remis : David Favre.")
    within("[data-testid='parcels-closed']") { expect(page).to have_content("Remis").and have_link("Signature") }
    with_tenant(acme) do
      expect(parcel.reload.status).to eq("collected")
      expect(parcel.signature_sha256).to eq(Digest::SHA256.hexdigest(parcel.signature.download))
    end
  ensure
    FileUtils.rm_f(label) if label
  end

  it "règle le délai de relance des colis du site (administrateur)" do
    sign_in_through_ui("b.keller")
    click_link "Sites"
    click_link "Acme — siège"
    fill_in "Relance d'un colis non retiré (heures après le dernier avis ; 0 = aucune ; 3 relances au plus, puis plus aucune)", with: "48"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(site.site_tenant_for(acme).reload.site_settings.parcel_reminder_hours).to eq(48)
  end
end
