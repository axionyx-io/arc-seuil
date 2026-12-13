# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07 (notification par SMS au choix du VISITEUR : accord donné ou retiré par lui-même, par le
# lien de son invitation ou au kiosque ; l'hôte ne coche jamais à sa place), VIS-14 (rappel de la veille par SMS), NOT-03
# (accès Wi-Fi par SMS), INT-12 (remise par la passerelle de l'entité, ici la simulation). De l'écran du visiteur au SMS
# reçu : jobs exécutés comme par la file.
RSpec.describe "Parcours : SMS choisis par le visiteur (NOT-07)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def run_queued(class_name)
    SolidQueue::Job.where(class_name: class_name, finished_at: nil).order(:id).each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
  end

  it "accepte les SMS par le lien de son invitation, puis reçoit le rappel de la veille par SMS au lieu de l'e-mail" do
    participation = with_tenant(acme) do
      type = VisitorType.find_by!(key: "visitor")
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: 3.days.from_now.change(hour: 10))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: nil))
    end
    text = with_tenant(acme) { VisitorMailer.with(visit_visitor: participation).invitation.message.text_part.decoded }
    expect(text).to include("rappel de la veille et l'accès Wi-Fi par SMS")
    link = text[/#{Regexp.escape(I18n.t("visitor_mailer.invitation.sms", locale: :fr))}\s+(\S+)/, 1]
    visit URI(link).request_uri
    within("[data-testid='sms-form']") do
      fill_in "Numéro de mobile (avec l'indicatif, par exemple +41)", with: "079 123 45 67"
      click_button "Recevoir les SMS à ce numéro"
    end
    expect(page).to have_css("[data-testid='sms-saved']", text: "vous recevrez le rappel")
    # (ordre d'Axionyx du 28/11, lot C ; relecture du guide illustré) : le numéro enregistré est rappelé,
    # masqué (indicatif et deux derniers chiffres), jamais en clair.
    expect(page).to have_css("[data-testid='sms-number']", text: "Numéro enregistré : +41 •• ••• •• 67")
    expect(page).to have_no_content("123 45").and have_no_content("791234567")
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/lien-sms-numero-masque.png").to_s, scale: "css") }
    expect(with_tenant(acme) { participation.reload.sms_opt_in }).to be(true)

    zone = site.zone
    scheduled_at = with_tenant(acme) { participation.visit.scheduled_at }
    eve = (scheduled_at.in_time_zone(zone).to_date - 1).in_time_zone(zone).change(hour: 18)
    with_tenant(acme) { VisitReminder.run!(now: eve) }
    run_queued("SmsDeliveryJob")
    sms = Seuil::Adapters::Sms::Fake.deliveries.sole
    expect(sms[:to]).to eq("+41791234567")
    expect(sms[:body]).to start_with("Rappel").and include("Acme SA", "Acme — siège")
    expect(with_tenant(acme) { Notification.where(template: "visitor_mailer.reminder").count }).to eq(0)
    expect(with_tenant(acme) { Notification.find_by!(channel: "sms").status }).to eq("sent")
  end

  it "retire son accord par le même lien : la participation n'accepte plus les SMS" do
    participation = with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: VisitorType.find_by!(key: "visitor"), scheduled_at: 3.days.from_now.change(hour: 10))
      create(:visit_visitor, visit: visit, sms_opt_in: true, visitor: create(:visitor, email: "marie@radium.example", phone: "+41791234567"))
    end
    token = with_tenant(acme) { VisitLink.issue!(visit: participation.visit, visitor: participation.visitor, purpose: "sms", uses: 10).last }
    visit "/visit/#{token}"
    expect(page).to have_css("[data-testid='sms-number']", text: "Numéro enregistré : +41 •• ••• •• 67")
    expect(page).to have_no_content("791234567")
    click_button "Ne plus recevoir de SMS"
    expect(page).to have_css("[data-testid='sms-saved']", text: "vous ne recevrez aucun SMS")
    expect(with_tenant(acme) { participation.reload.sms_opt_in }).to be(false)
  end

  it "coche au kiosque « Recevoir l'accès Wi-Fi par SMS », puis reçoit l'accès Wi-Fi par SMS", :midday do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    with_tenant(acme) do
      type = VisitorType.find_by!(key: "visitor")
      type.update!(send_wifi: true)
      type.form_fields.find_by!(key: "phone").update!(requirement: "optional")
      st = site.site_tenant_for(acme)
      st.update!(settings: st.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Invites",
                 wifi_passphrase: "Phrase-du-Jour-26", wifi_passphrase_updated_at: Time.current)
    end
    code = create(:kiosk, site: site).issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    fill_in "Téléphone", with: "079 123 45 67"
    check "Recevoir l'accès Wi-Fi par SMS à ce numéro"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
    click_button "Continuer" if page.has_button?("Continuer", wait: 2)
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e", wait: 15)
    # Décision 21h33 : accord PAR USAGE, la case Wi-Fi ne vaut que pour le SMS Wi-Fi de cette visite.
    expect(with_tenant(acme) { VisitVisitor.sole.then { |vv| [ vv.sms_wifi_consent, vv.sms_opt_in, vv.visitor.sms_consent_at ] } }).to eq([ true, false, nil ])
    run_queued("WifiCredentialJob")
    run_queued("SmsDeliveryJob")
    expect(Seuil::Adapters::Sms::Fake.deliveries.sole).to include(to: "+41791234567")
    expect(Seuil::Adapters::Sms::Fake.deliveries.sole[:body]).to include("Acme-Invites", "Phrase-du-Jour-26")
  end
end
