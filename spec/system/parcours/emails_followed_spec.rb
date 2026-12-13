# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-03 (QR de l'invitation DÉCODÉ, par la bibliothèque du kiosque, puis présenté au kiosque ;
# liens de signature et d'annulation suivis), NOT-02 (liens de l'e-mail de confirmation suivis jusqu'à leur effet),
# NOT-03 (e-mail Wi-Fi à l'arrivée : objet, réseau, mot de passe, QR WIFI décodé, langue de l'entité), INT-07 (.ics de
# chaque pré-annonce : série récurrente et import de liste). Chaque e-mail est celui que la file envoie réellement
# (jobs exécutés) après une action à l'écran.
RSpec.describe "Parcours : e-mails reçus et suivis (VIS-03, NOT-02, NOT-03, INT-07)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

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

  def deliver_all
    run_queued("WifiCredentialJob")
    run_queued("NotificationDeliveryJob")
  end

  # Décode une image de QR avec qr-scanner (version de la bibliothèque du kiosque, construction qui embarque son
  # worker), dans une page vierge de Chromium : aucune connaissance du jeton côté test.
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

  # Liens personnels de l'invitation ; la page publique de confidentialité (RGPD-03, sans jeton) n'en est pas un.
  def links(mail)
    mail.text_part.decoded.scan(%r{https?://\S+/visit/[^\s)]+}).map { |url| URI(url).request_uri }.reject { |path| path.start_with?("/visit/privacy/") }
  end

  # Pré-annonce à l'écran par la réception, invitation envoyée par la file : rend l'e-mail reçu.
  def invite(name, email)
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    yield if block_given?
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre"
    within("[data-testid='visitors']") do
      find("input[aria-label='Prénom']").fill_in(with: "Marie")
      find("input[aria-label='Nom']").fill_in(with: name)
      find("input[aria-label='E-mail']").fill_in(with: email)
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Marie #{name}")
    deliver_all
    ActionMailer::Base.deliveries.select { |mail| mail.to == [ email ] }.sole
  end

  it "ne décode rien d'une image sans QR (contre-épreuve du décodeur)" do
    visit "/app"
    expect { decode_qr(File.binread(Rails.root.join("spec/fixtures/files/theme/fond.png"))) }.to raise_error(/No QR code found/i)
  end

  # Heure FIXÉE : la visite est datée Date.current (UTC) ; entre 00 h et 01 h à Zurich, c'était hier.
  it "décode le QR de l'invitation et l'arrivée du visiteur se fait au kiosque avec ce QR", :midday do
    mail = invite("Curie", "marie@radium.example") { fill_in "Date", with: Date.current.iso8601 }
    token = decode_qr(mail.attachments.find { |a| a.filename == "qr.png" }.decoded)
    expect(token).to be_present
    expect(token).not_to include("Curie") # jeton signé, aucun nom en clair

    Capybara.reset_session!
    activate_kiosk(create(:kiosk, site: site))
    click_button "J'ai un rendez-vous"
    present_qr(token)
    expect(confirm_identity!).to include("Marie C. ?") # V2-4 : « Est-ce bien vous ? », prénom et initiale seulement
    read_policy_to_end
    sign_on_pad
    click_button "J'ai lu et j'accepte"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre")
    expect(with_tenant(acme) { CheckIn.joins(:visitor).pluck("visitors.last_name") }).to eq([ "Curie" ])
  end

  it "suit les liens de l'invitation : signer le règlement à l'avance, puis annuler la venue" do
    mail = invite("Curie", "marie@radium.example") { fill_in "Date", with: (Date.current + 2).iso8601 }
    found = links(mail)
    # Lien de signature, lien de l'accord SMS (NOT-07, choix du visiteur), puis lien d'annulation (invitation.text.erb).
    expect(found.size).to eq(3)
    sign, _sms, cancel = found

    Capybara.reset_session!
    visit sign
    expect(page).to have_content("Règlement de la maison")
    check "J'ai lu le règlement en entier"
    sign_on_pad
    click_button "J'ai lu et j'accepte"
    expect(page).to have_css("[data-testid='signed']")
    expect(with_tenant(acme) { Signature.pluck(:via) }).to eq([ "link" ])

    visit cancel
    check "Je confirme ne pas pouvoir venir"
    click_button "Annuler ma venue"
    expect(page).to have_css("[data-testid='cancelled']")
    expect(with_tenant(acme) { Visit.sole.visit_visitors.sole.status }).to eq("cancelled")
  end

  it "joint à l'invitation d'une série un .ics récurrent, et à chaque visiteur importé son .ics" do
    start = Date.current + 1
    mail = invite("Curie", "marie@radium.example") do
      fill_in "Date", with: start.iso8601
      within("[data-testid='recurrence']") do
        select "Chaque semaine", from: "Fréquence"
        fill_in "Jusqu'au (inclus, un an au plus)", with: (start + 21).iso8601
      end
    end
    ics = MeetingMime.calendar(mail).decoded
    expect(ics).to include("METHOD:REQUEST").and match(/^RRULE:FREQ=WEEKLY;.*UNTIL=#{(start + 21).strftime('%Y%m%d')}/)
    expect(ics.scan("BEGIN:VEVENT").size).to eq(1) # une série, pas quatre invitations

    ActionMailer::Base.deliveries.clear
    list = Rails.root.join("tmp/import-avec-emails.csv")
    File.write(list, "Prénom;Nom;E-mail\nIrène;Joliot;irene@radium.example\nFrédéric;Joliot;frederic@radium.example\n")
    visit "/app#/visits/new"
    select "Groupe", from: "Type de visite"
    attach_file "Importer une liste (CSV ou Excel, 500 lignes au plus)", list
    expect(page).to have_css("[data-testid='import-message']", text: "Visiteurs importés : 2.")
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre"
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Irène Joliot")
    deliver_all
    calendars = ActionMailer::Base.deliveries.to_h { |m| [ m.to.sole, MeetingMime.calendar(m)&.decoded ] }
    expect(calendars.keys).to contain_exactly("irene@radium.example", "frederic@radium.example")
    expect(calendars.values).to all(include("BEGIN:VEVENT").and(include("METHOD:REQUEST")))
  ensure
    FileUtils.rm_f(list) if list
  end

  # Audit neutre du 26/11 : l'accès Wi-Fi part dans la langue du parcours à la borne (ici le français), même quand
  # la langue par défaut de l'entité est l'allemand.
  it "envoie à l'arrivée l'accès Wi-Fi : objet, réseau, mot de passe et QR WIFI décodé, dans la langue du parcours" do
    acme.update!(default_locale: "de")
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Guest",
                        wifi_passphrase: "Phrase-du-Jour-2026", wifi_passphrase_updated_at: Time.current)
    with_tenant(acme) { Policy.update_all(active: false) } # rubocop:disable Rails/SkipsModelValidations
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    fill_in "E-mail", with: "marie@radium.example"
    click_button "Continuer"
    fill_in "host-query", with: "Kel"
    click_button "Beat Keller"
    expect(page).to have_css("[data-testid='wifi-sent']")
    deliver_all

    mail = ActionMailer::Base.deliveries.select { |m| m.to == [ "marie@radium.example" ] }.sole
    expect(mail.subject).to eq("Votre accès Wi-Fi\u00A0: Acme — siège")
    expect(mail.text_part.decoded).to include("Bonjour Marie Curie,", "Réseau\u00A0: Acme-Guest", "Mot de passe\u00A0: Phrase-du-Jour-2026")
    qr = decode_qr(mail.attachments.find { |a| a.filename == "wifi.png" }.decoded)
    expect(qr).to eq("WIFI:T:WPA;S:Acme-Guest;P:Phrase-du-Jour-2026;;")
  end
end
