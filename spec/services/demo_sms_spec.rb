# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07 (SMS au visiteur : rappel, Wi-Fi), URG-07 (SMS d'évacuation), INT-12 (passerelle SMS),
# INT-03 (envois e-mail), NOT-04 (contenu minimal). Refonte visuelle 27/11, points 9 et 18 — ordre d'Axionyx du 27/11 21h07 :
# « Alors tu remplaces le SMS par un mail pour la démo. » En démonstration, chaque SMS est remis par e-mail (texte EXACT) :
# toujours dans la boîte de démonstration, et EN PLUS par l'API arc-notifications d'AXIONYX, mais seulement vers une
# adresse de la liste blanche (SEUIL_DEMO_SMS_EMAIL_ALLOWLIST), sous un plafond quotidien compté de façon atomique ; tout
# échec du relais se replie proprement (l'e-mail reste dans la boîte, la ligne le dit, l'évacuation continue).
RSpec.describe DemoSms, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Acme — Lausanne", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:url) { "https://api.example.test/api/arc-notifications" }
  let(:endpoint) { "#{url}/send" }
  let(:settings) { { allowlist: [ "equipe@acme.example", "Delta@Acme.example" ], daily_max: 30, url: url, token: "jeton-demo-42", mailbox: "sms-demo@demo.invalid" } }
  let(:accepted) { { message_id: "m-1", status: "sent", channel: "email", accepted_recipients: [ "x" ], rejected_recipients: [], errors: [] } }

  before do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("demo_email")
    allow(described_class).to receive(:settings).and_return(settings)
    stub_request(:post, endpoint).to_return(status: 200, body: accepted.to_json, headers: { "Content-Type" => "application/json" })
  end

  after { SolidQueue::Job.where(class_name: %w[SmsDeliveryJob NotificationDeliveryJob DemoSmsRelayJob EvacuationSmsJob]).delete_all }

  def participation!(email:, phone: "079 123 45 67")
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.from_now)
      visitor = create(:visitor, last_name: "Curie", email: email, phone: phone)
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true)
    end
  end

  def remind!(participation)
    with_tenant(acme) do
      Notifier.sms(template: "sms.visit_reminder", to: participation.visitor.phone, locale: "fr", visit: participation.visit,
                   params: { visit_visitor: participation })
    end
  end

  # Exécute les jobs en file (remise du SMS, e-mail de la boîte de démonstration, relais réel) jusqu'au dernier.
  def run_jobs
    5.times do
      pending = SolidQueue::Job.where(class_name: %w[SmsDeliveryJob NotificationDeliveryJob DemoSmsRelayJob EvacuationSmsJob], finished_at: nil).order(:id).to_a
      break if pending.empty?

      pending.each { |job| job.update!(finished_at: Time.current) && ActiveJob::Base.execute(job.arguments) }
    end
  end

  def sms_row = with_tenant(acme) { Notification.where(channel: "sms").order(:id).last }
  def text_of(mail) = mail.text_part ? mail.text_part.decoded : mail.body.decoded

  describe "liste blanche (a)" do
    it "n'appelle JAMAIS l'API pour une adresse hors de la liste ; l'e-mail reste dans la boîte de démonstration" do
      remind!(participation!(email: "marie@radium.example"))
      run_jobs
      expect(a_request(:any, /arc-notifications/)).not_to have_been_made
      expect(sms_row).to have_attributes(status: "sent", simulated: true, demo_relay: "not_listed")
      mail = ActionMailer::Base.deliveries.sole
      expect(mail.to).to eq([ "marie@radium.example" ])
      expect(mail.subject).to start_with("SMS (démonstration) — ")
    end

    it "relaie à une adresse de la liste (casse ignorée), avec le jeton, une clé d'idempotence ASCII et le gabarit fixe" do
      remind!(participation!(email: "delta@acme.EXAMPLE"))
      run_jobs
      body = with_tenant(acme) { SmsText.render("sms.visit_reminder", { visit_visitor: VisitVisitor.last }, locale: "fr") }
      expect(a_request(:post, endpoint).with do |request|
        json = JSON.parse(request.body)
        request.headers["X-Arc-Notifications-Token"] == "jeton-demo-42" && request.headers["X-Idempotency-Key"].to_s.match?(/\A[\x21-\x7e]{8,128}\z/) &&
          json["channel"] == "email" && json["to"] == [ "delta@acme.example" ] && json["subject"] == "SMS (démonstration) — Rappel de visite" &&
          json["body"].include?("Type\u00A0: Rappel de visite") && !json["body"].include?(body)
      end).to have_been_made.once
      expect(sms_row.demo_relay).to eq("relayed")
      expect(ActionMailer::Base.deliveries.size).to eq(1) # toujours aussi dans la boîte de démonstration
    end

    # Décision D3 d'Axionyx (27/11 23h38) : clé arc-notifications DÉDIÉE (X-Api-Key), jamais le jeton de service d'AXIONYX.
    it "avec une clé d'API dédiée, l'envoie en X-Api-Key et n'envoie aucun jeton de service" do
      settings[:token] = ""
      settings[:api_key] = "ank_demo_cle_dediee"
      remind!(participation!(email: "delta@acme.example"))
      run_jobs
      expect(a_request(:post, endpoint).with do |request|
        request.headers["X-Api-Key"] == "ank_demo_cle_dediee" && !request.headers.key?("X-Arc-Notifications-Token")
      end).to have_been_made.once
      expect(sms_row.demo_relay).to eq("relayed")
    end

    it "n'envoie rien à l'API même si le job de relais est rejoué pour une adresse sortie de la liste" do
      remind!(participation!(email: "equipe@acme.example"))
      settings[:allowlist] = [] # liste vidée entre la remise et le relais
      run_jobs
      expect(a_request(:any, /arc-notifications/)).not_to have_been_made
      expect(sms_row.demo_relay).to eq("not_listed")
    end

    it "liste blanche vide : aucun envoi réel" do
      settings[:allowlist] = []
      remind!(participation!(email: "equipe@acme.example"))
      run_jobs
      expect(a_request(:any, /arc-notifications/)).not_to have_been_made
    end
  end

  describe "plafond quotidien (b)" do
    it "au-delà du plafond, aucun appel à l'API : l'e-mail reste dans la boîte et la ligne dit « plafond atteint »" do
      settings[:daily_max] = 2
      3.times { remind!(participation!(email: "equipe@acme.example")) }
      run_jobs
      expect(a_request(:post, endpoint)).to have_been_made.twice
      rows = with_tenant(acme) { Notification.where(channel: "sms").order(:id).map(&:demo_relay) }
      expect(rows).to eq(%w[relayed relayed capped])
      expect(ActionMailer::Base.deliveries.size).to eq(3)
    end
  end

  # (L4 de la G5, ordre d'Axionyx du 28/11, lot C) : la copie par e-mail d'un SMS de démonstration est un
  # e-mail vers un visiteur ; elle compte dans DAILY_VISITOR_EMAILS_MAX (Notifier.email) et, quota atteint, ni la copie ni
  # le relais réel ne partent ; refus tracé (ligne, journal d'audit).
  describe "quota d'e-mails visiteurs" do
    it "quota atteint : ni copie dans la boîte, ni relais réel ; la ligne dit « quota » et le refus est journalisé" do
      stub_const("Notifier::DAILY_VISITOR_EMAILS_MAX", 1)
      remind!(participation!(email: "equipe@acme.example"))
      run_jobs
      remind!(participation!(email: "equipe@acme.example"))
      run_jobs
      expect(ActionMailer::Base.deliveries.size).to eq(1)
      expect(a_request(:post, endpoint)).to have_been_made.once
      expect(sms_row.demo_relay).to eq("quota")
      expect(with_tenant(acme) { AuditEvent.where(action: "notification.failed").map { |e| e.after_data["reason"] } }).to include("visitor_quota")
    end

    it "la copie compte dans le quota des invitations (Notifier.email refuse au-delà)" do
      stub_const("Notifier::DAILY_VISITOR_EMAILS_MAX", 1)
      remind!(participation!(email: "marie@radium.example"))
      run_jobs
      expect(with_tenant(acme) { Notifier.quota_available? }).to be(false)
      expect { with_tenant(acme) { Notifier.email(mailer: "DemoSmsMailer", action: "sms", to: "x@acme.example", locale: "fr", visit: nil, params: { sms_notification: sms_row }) } }
        .to raise_error(Notifier::QuotaReached)
    end
  end

  describe "repli (c)" do
    {
      "401" => [ ->(stub) { stub.to_return(status: 401, body: { detail: "jeton-demo-42 refusé" }.to_json) }, "failed_http_401" ],
      "status failed" => [ ->(stub) { stub.to_return(status: 200, body: { status: "failed", channel: "email" }.to_json) }, "failed_status" ],
      "canal autre" => [ ->(stub) { stub.to_return(status: 200, body: { status: "sent", channel: "sms" }.to_json) }, "failed_status" ],
      "délai" => [ ->(stub) { stub.to_timeout }, "failed_timeout" ],
      "réseau" => [ ->(stub) { stub.to_raise(Errno::ECONNREFUSED) }, "failed_network" ]
    }.each do |name, (response, code)|
      it "#{name} : e-mail toujours dans la boîte de démonstration, ligne marquée #{code}, jamais le jeton" do
        response.call(stub_request(:post, endpoint))
        remind!(participation!(email: "equipe@acme.example"))
        expect { run_jobs }.not_to raise_error
        expect(sms_row).to have_attributes(status: "sent", demo_relay: code)
        expect(sms_row.attributes.values.join(" ")).not_to include("jeton-demo-42")
        expect(ActionMailer::Base.deliveries.size).to eq(1)
      end
    end

    it "relais non réglé (URL ou jeton absents) : aucun appel, motif court" do
      settings[:token] = ""
      remind!(participation!(email: "equipe@acme.example"))
      run_jobs
      expect(a_request(:any, /arc-notifications/)).not_to have_been_made
      expect(sms_row.demo_relay).to eq("failed_unconfigured")
    end

    it "évacuation : un relais refusé (401) n'arrête jamais l'alerte, tous les présents sont « envoyés »" do
      stub_request(:post, endpoint).to_return(status: 401, body: "{}")
      security = with_tenant(acme) { create(:user).tap { |u| create(:role_assignment, user: u, role: Role.built_in.find_by!(key: "security")) } }
      2.times do |i|
        with_tenant(acme) do
          visit = create(:visit, site: hall)
          visitor = create(:visitor, last_name: "Présent#{i}", email: "equipe@acme.example", phone: "+41 79 000 00 1#{i}")
          create(:visit_visitor, visit: visit, visitor: visitor)
          create(:check_in, visit: visit, site: hall, visitor: visitor)
        end
      end
      context = AuthContext.new(security, acme)
      evacuation, = CrossTenant::Emergency.start!(hall, context, drill: false)
      CrossTenant::Emergency.send_sms!(evacuation, context)
      expect { CrossTenant::Emergency.deliver_sms!(evacuation.id) }.not_to raise_error
      expect(evacuation.reload).to have_attributes(sms_count: 2, sms_sent_at: be_present)
      expect { run_jobs }.not_to raise_error
      rows = with_tenant(acme) { Notification.where(channel: "sms", template: "sms.evacuation").to_a }
      expect(rows.map(&:status)).to eq(%w[sent sent])
      expect(rows.map(&:demo_relay)).to eq(%w[failed_http_401 failed_http_401])
      expect(ActionMailer::Base.deliveries.size).to eq(2)
    end
  end

  describe "texte exact (d)" do
    it "l'e-mail porte le texte exact du SMS, le numéro prévu (masqué) et l'heure dans le fuseau du site" do
      participation = participation!(email: "marie@radium.example")
      travel_to(Time.utc(2026, 11, 27, 20, 30)) do
        remind!(participation)
        run_jobs
      end
      body = SmsText.render("sms.visit_reminder", { visit_visitor: participation }, locale: "fr")
      mail = ActionMailer::Base.deliveries.sole
      at = I18n.l(Time.utc(2026, 11, 27, 20, 30).in_time_zone("Europe/Zurich"), format: :short, locale: :fr)
      expect(text_of(mail)).to include(body, "+41•••67", at, "Europe/Zurich", "Démo\u00A0: ce SMS est remis par e-mail.")
      expect(text_of(mail)).not_to include("+41791234567")
      expect(mail.subject).to eq("SMS (démonstration) — #{body.first(50)}…") if body.length > 50
      expect(sms_row.demo_body).to eq(body)
    end

    it "accès Wi-Fi par SMS : texte exact (réseau, code, échéance) dans l'e-mail" do
      participation = participation!(email: "marie@radium.example")
      check_in = with_tenant(acme) { create(:check_in, visit: participation.visit, site: hall, visitor: participation.visitor) }
      credential = with_tenant(acme) { create(:wifi_credential, check_in: check_in, ssid: "Acme-Guest", password: "phrase-wifi", delivery: "sms") }
      with_tenant(acme) do
        Notifier.sms(template: "sms.wifi", to: "079 123 45 67", locale: "fr", visit: participation.visit, params: { wifi_credential: credential })
      end
      run_jobs
      body = SmsText.render("sms.wifi", { wifi_credential: credential }, locale: "fr")
      expect(text_of(ActionMailer::Base.deliveries.sole)).to include(body, "phrase-wifi")
    end

    it "sans adresse e-mail de la personne : remis à la boîte de démonstration, jamais à l'API" do
      remind!(participation!(email: nil))
      run_jobs
      expect(ActionMailer::Base.deliveries.sole.to).to eq([ "sms-demo@demo.invalid" ])
      expect(a_request(:any, /arc-notifications/)).not_to have_been_made
      expect(sms_row.demo_relay).to eq("no_email")
    end
  end

  # (L1 de la G5, ordre d'Axionyx du 28/11, lot C) : le VRAI e-mail (API arc-notifications) ne reprend
  # jamais un texte saisi par un compte (nom de l'entité, du site, SSID, phrase Wi-Fi) : gabarit fixe, type du SMS et heure
  # seulement. Le texte exact reste dans la boîte de démonstration (interne) et dans l'aperçu de « Envois ».
  describe "relais réel : gabarit fixe, jamais un texte saisi" do
    let(:trap_site) { create(:site, name: "PIÈGE-SITE <b>clique ici</b>", time_zone: "Europe/Zurich", tenants: [ acme ]) }

    def relayed_json
      json = nil
      expect(a_request(:post, endpoint).with { |request| json = JSON.parse(request.body) }).to have_been_made.once
      json
    end

    it "rappel : ni le nom du site ni celui de l'entité dans l'objet ou le corps relayés ; le texte exact reste dans la boîte" do
      participation = with_tenant(acme) do
        visit = create(:visit, site: trap_site, scheduled_at: 1.day.from_now)
        visitor = create(:visitor, last_name: "Curie", email: "equipe@acme.example", phone: "079 123 45 67")
        create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true)
      end
      remind!(participation)
      run_jobs
      json = relayed_json
      [ json["subject"], json["body"] ].each do |text|
        expect(text).not_to include("PIÈGE-SITE")
        expect(text).not_to include(acme.name)
      end
      expect(json["subject"]).to eq("SMS (démonstration) — Rappel de visite")
      expect(json["body"]).to include("Démo\u00A0: ce SMS est remis par e-mail.", "+41•••67", "Rappel de visite", "Envois")
      expect(text_of(ActionMailer::Base.deliveries.sole)).to include("PIÈGE-SITE") # copie interne : texte exact
    end

    it "Wi-Fi : ni le SSID ni la phrase dans le relais" do
      participation = participation!(email: "equipe@acme.example")
      check_in = with_tenant(acme) { create(:check_in, visit: participation.visit, site: hall, visitor: participation.visitor) }
      credential = with_tenant(acme) { create(:wifi_credential, check_in: check_in, ssid: "PIÈGE-SSID", password: "phrase-secrete", delivery: "sms") }
      with_tenant(acme) do
        Notifier.sms(template: "sms.wifi", to: "079 123 45 67", locale: "fr", visit: participation.visit, params: { wifi_credential: credential })
      end
      run_jobs
      json = relayed_json
      expect("#{json['subject']} #{json['body']}").not_to include("PIÈGE-SSID")
      expect("#{json['subject']} #{json['body']}").not_to include("phrase-secrete")
      expect(json["subject"]).to eq("SMS (démonstration) — Accès Wi-Fi invité")
    end

    it "gabarit fixe dans chaque langue (FR, DE, EN)" do
      %w[fr de en].each do |locale|
        I18n.with_locale(locale) do
          expect(I18n.t("demo_sms.relay.templates").keys.map(&:to_s)).to match_array(%w[visit_reminder wifi evacuation])
          expect(I18n.t("demo_sms.relay.see_app")).to be_present
        end
      end
    end
  end

  describe "hors démonstration : rien ne change" do
    it "SMS factice : aucun contenu stocké, aucun e-mail, aucun relais" do
      allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("fake")
      remind!(participation!(email: "equipe@acme.example"))
      run_jobs
      expect(sms_row).to have_attributes(status: "sent", demo_body: nil, demo_relay: nil)
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(a_request(:any, /arc-notifications/)).not_to have_been_made
    end

    it "mode démonstration éteint : l'adaptateur de démonstration refuse, rien n'est stocké ni envoyé" do
      allow(Seuil::Demo).to receive(:enabled?).and_return(false)
      remind!(participation!(email: "equipe@acme.example"))
      run_jobs
      expect(sms_row).to have_attributes(status: "failed", demo_body: nil, demo_relay: nil)
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(a_request(:any, /arc-notifications/)).not_to have_been_made
    end
  end

  it "l'effacement d'une personne (RGPD-04) emporte le texte stocké du SMS de démonstration" do
    participation = participation!(email: "marie@radium.example")
    remind!(participation)
    run_jobs
    with_tenant(acme) { DataSubject.new(participation.visitor).erase! }
    expect(with_tenant(acme) { Notification.where.not(demo_body: nil).count }).to eq(0)
  end
end
