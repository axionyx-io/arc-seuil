# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07 (notification par SMS, passerelle paramétrable), NOT-04 (contenu minimal des SMS),
# INT-12 (suivi de remise). Notifier.sms sur le modèle de Notifier.email : liste blanche, ligne `notifications`, job,
# quota ; remise par l'adaptateur de l'entité ; branché sur le rappel de la veille (VIS-14) et le Wi-Fi (NOT-03) au
# choix du visiteur, jamais pour un groupe.
RSpec.describe Notifier, ".sms", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:site) { create(:site, name: "Acme — Lausanne", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:host) { with_tenant(acme) { create(:user, name: "David Favre") } }
  let(:queued_params) { {} }

  def participation!(sms: true, phone: "079 123 45 67", email: "marie@radium.example", at: zone.local(2026, 11, 13, 10, 30),
                     type: nil, created: zone.local(2026, 11, 10, 9, 0))
    build = lambda do
      with_tenant(acme) do
        visit = create(:visit, site: site, host_user: host, scheduled_at: at, purpose: "Audit confidentiel",
                               visitor_type: type || create(:visitor_type))
        visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: email, phone: phone)
        create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: sms)
      end
    end
    created ? travel_to(created) { build.call } : build.call # created: nil sous :midday (horloge déjà figée)
  end

  def sms_rows = with_tenant(acme) { Notification.where(channel: "sms").order(:id).to_a }
  def deliver_all = with_tenant(acme) { sms_rows.select { |n| n.status == "queued" }.each { |n| SmsDeliveryJob.perform_now(n, params_of(n)) } }

  def params_of(notification) = queued_params.fetch(notification.id)

  before { allow(SmsDeliveryJob).to receive(:perform_later) { |notification, params| queued_params[notification.id] = params } }

  describe "Notifier.sms" do
    it "écrit une ligne au numéro E.164, met la remise en job et la passe « sent » par l'adaptateur de l'entité" do
      participation = participation!
      notification = with_tenant(acme) do
        described_class.sms(template: "sms.visit_reminder", to: "079 123 45 67", locale: "fr", visit: participation.visit,
                     params: { visit_visitor: participation })
      end
      expect(notification).to have_attributes(channel: "sms", recipient: "+41791234567", status: "queued", template: "sms.visit_reminder")
      deliver_all
      expect(notification.reload).to have_attributes(status: "sent", provider_ref: start_with("S-"))
      sent = Seuil::Adapters::Sms::Fake.deliveries.sole
      expect(sent[:to]).to eq("+41791234567")
      expect(sent[:body]).to include("Acme SA", "Acme — Lausanne", "13")
    end

    it "refuse un gabarit hors liste, consigne un numéro absent ou invalide sans le garder, respecte le quota du jour" do
      participation = participation!
      with_tenant(acme) do
        expect { described_class.sms(template: "sms.libre", to: "+41791234567", locale: "fr", visit: nil, params: {}) }.to raise_error(ArgumentError)
        failed = described_class.sms(template: "sms.visit_reminder", to: "abc", locale: "fr", visit: participation.visit, params: {})
        expect(failed).to have_attributes(status: "failed", recipient: nil, error: "numéro absent ou invalide")
        stub_const("Notifier::DAILY_SMS_MAX", 0)
        expect { described_class.sms(template: "sms.visit_reminder", to: "+41791234567", locale: "fr", visit: nil, params: {}) }
          .to raise_error(Notifier::QuotaReached)
      end
    end

    it "garde le contenu minimal dans les trois langues : ni nom du visiteur ou de l'hôte, ni motif, ni téléphone, 320 caractères au plus" do
      participation = participation!
      wifi = with_tenant(acme) do
        check_in = create(:check_in, visit: participation.visit, visitor: participation.visitor, site: site)
        WifiCredential.create!(check_in: check_in, external_id: "x", adapter: "fake", ssid: "Acme-Invites", username: "-", password: "4815162342",
                               valid_from: Time.current, valid_until: 2.hours.from_now, delivery: "sms", auth: "voucher")
      end
      cases = { "sms.visit_reminder" => { visit_visitor: participation }, "sms.wifi" => { wifi_credential: wifi }, "sms.evacuation" => { site: site } }
      expect(cases.keys).to match_array(SmsText::TEMPLATES) # un gabarit ajouté sans contrôle ici fait échouer cet exemple
      %w[fr de en].each do |locale|
        cases.each do |template, params|
          text = with_tenant(acme) { SmsText.render(template, params, locale: locale) }
          expect(text.length).to be <= Seuil::Adapters::Sms::Base::MAX_LENGTH
          expect(text).not_to include("Curie", "Marie", "Favre", "Audit confidentiel", "123 45 67", "Radium")
          expect(text).not_to match(/translation missing/i)
        end
      end
      expect(with_tenant(acme) { SmsText.render("sms.wifi", cases["sms.wifi"], locale: "fr") }).to include("Acme-Invites", "4815162342")
    end
  end

  # Anti-pompage (fraude IRSF ; revue sécurité et condition de la G5 du 13/11) : indicatifs permis par entité, plafond
  # de l'entité et plafond de toute la plateforme, journal sans numéro.
  describe "anti-pompage" do
    let(:globex) { create(:tenant, :globex) }

    def notify(to, template: "sms.visit_reminder")
      described_class.sms(template: template, to: to, locale: "fr", visit: nil, params: {})
    end

    it "refuse un numéro surtaxé international avant toute file, journalisé sans le numéro ; accepte un numéro suisse" do
      logged = []
      allow(Rails.logger).to receive(:info) { |line| logged << line }
      refused = with_tenant(acme) { notify("+88212345678") }
      expect(refused).to have_attributes(status: "failed", recipient: nil, error: "country_not_allowed")
      expect(SmsDeliveryJob).not_to have_received(:perform_later)
      accepted = with_tenant(acme) { notify("+41791234567") }
      expect(accepted).to have_attributes(status: "queued", recipient: "+41791234567")
      expect(SmsDeliveryJob).to have_received(:perform_later).once
      audit = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "notification.failed" }
      expect(audit.map { |e| e.after_data&.dig("reason") }).to eq([ "country_not_allowed" ])
      expect((audit.map { |e| e.after.to_s } + logged).join).not_to include("88212345678")
    end

    it "suit la liste réglée pour l'entité : la France seulement chez Acme, la liste de la plateforme chez Globex" do
      acme.update!(settings: { "sms_country_codes" => %w[33] })
      expect(with_tenant(Tenant.find(acme.id)) { [ notify("+41791234567").error, notify("+33612345678").status ] }).to eq(%w[country_not_allowed queued])
      expect(with_tenant(globex) { notify("+41791234567").status }).to eq("queued")
      expect(build(:tenant, settings: { "sms_country_codes" => [ "882x" ] })).not_to be_valid
      expect(build(:tenant, settings: { "sms_country_codes" => [] })).not_to be_valid
    end

    it "s'arrête net au plafond de toute la plateforme et le journalise" do
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:sms_gateway, :platform_daily_max).and_return(2)
      with_tenant(acme) { notify("+41791234567") }
      with_tenant(globex) { notify("+41791234568") } # une autre entité consomme le même plafond
      warned = []
      allow(Rails.logger).to receive(:warn) { |line| warned << line }
      expect { with_tenant(acme) { notify("+41791234569") } }.to raise_error(Notifier::QuotaReached)
      expect(with_tenant(acme) { Notification.where(channel: "sms").count }).to eq(1)
      expect(warned.join).to include("sms.platform_quota_reached")
      reasons = CrossTenant::AuditTrail.events_for(acme).filter_map { |e| e.after_data&.dig("reason") if e.action == "notification.failed" }
      expect(reasons).to eq([ "platform_quota" ])
    end

    it "refuse l'accord SMS du visiteur (lien ou kiosque) pour un numéro d'un indicatif non permis" do
      expect(Seuil::Adapters::Sms::PhoneNumber.sendable("+882 1234 5678", acme)).to be_nil
      expect(Seuil::Adapters::Sms::PhoneNumber.sendable("+41 79 123 45 67", acme)).to eq("+41791234567")
    end
  end

  describe "remise et suivi" do
    let(:gateway) do
      Seuil::Adapters::Sms::Gateway.new(config: { base_url: "https://sms.acme.example", account: "AC1", token: "t", sender: "Acme", timeout: 2 })
    end
    let(:messages) { "https://sms.acme.example/2010-04-01/Accounts/AC1/Messages" }

    before do
      allow(Seuil::Adapters).to receive(:for).and_call_original
      allow(Seuil::Adapters).to receive(:for).with(:sms, tenant: anything).and_return(gateway)
    end

    def queued!
      participation = participation!
      with_tenant(acme) do
        Notifier.sms(template: "sms.visit_reminder", to: "+41791234567", locale: "fr", visit: participation.visit,
                     params: { visit_visitor: participation })
      end
    end

    it "n'envoie jamais deux fois, reprend une panne, relit la remise jusqu'à « delivered »" do
      notification = queued!
      stub_request(:post, "#{messages}.json").to_return(status: 503).then.to_return(status: 201, body: { sid: "SM9", status: "queued" }.to_json)
      job = SmsDeliveryJob.new(notification, queued_params.fetch(notification.id))
      expect { with_tenant(acme) { job.perform_now } }.not_to raise_error # reprise programmée par retry_on
      expect(notification.reload.status).to eq("queued")
      status_jobs = []
      allow(SmsStatusJob).to receive(:set) do |wait:|
        status_jobs << wait
        instance_double(ActiveJob::ConfiguredJob, perform_later: nil)
      end
      with_tenant(acme) { SmsDeliveryJob.perform_now(notification, queued_params.fetch(notification.id)) }
      expect(notification.reload).to have_attributes(status: "sent", provider_ref: "SM9")
      with_tenant(acme) { SmsDeliveryJob.perform_now(notification, queued_params.fetch(notification.id)) } # rejeu : rien ne repart
      expect(a_request(:post, "#{messages}.json")).to have_been_made.twice
      expect(status_jobs).to eq([ SmsStatusJob::FIRST_CHECK ])

      stub_request(:get, "#{messages}/SM9.json").to_return(status: 200, body: { status: "sent" }.to_json)
        .then.to_return(status: 200, body: { status: "delivered" }.to_json)
      with_tenant(acme) { SmsStatusJob.perform_now(notification, 0) }
      expect(notification.reload.status).to eq("sent")
      expect(status_jobs.last).to eq(15.minutes)
      with_tenant(acme) { SmsStatusJob.perform_now(notification, 1) }
      expect(notification.reload.status).to eq("delivered")
    end

    it "marque « failed » un refus définitif ou une remise échouée, journalisé sans numéro" do
      notification = queued!
      stub_request(:post, "#{messages}.json").to_return(status: 400, body: { error_code: 21_211, message: "+41791234567 invalid" }.to_json)
      with_tenant(acme) { SmsDeliveryJob.perform_now(notification, queued_params.fetch(notification.id)) }
      expect(notification.reload).to have_attributes(status: "failed", error: "passerelle SMS HTTP 400 (code 21211)")
      expect([ SmsCredits.used(:platform, 0, Date.current), SmsCredits.used(:tenant, acme.id, Date.current) ]).to eq([ 0, 0 ]) # rien n'est parti : crédits rendus

      other = queued!
      stub_request(:post, "#{messages}.json").to_return(status: 201, body: { sid: "SM10", status: "queued" }.to_json)
      allow(SmsStatusJob).to receive(:set).and_return(instance_double(ActiveJob::ConfiguredJob, perform_later: nil))
      with_tenant(acme) { SmsDeliveryJob.perform_now(other, queued_params.fetch(other.id)) }
      stub_request(:get, "#{messages}/SM10.json").to_return(status: 200, body: { status: "undelivered" }.to_json)
      with_tenant(acme) { SmsStatusJob.perform_now(other.reload, 0) }
      expect(other.reload).to have_attributes(status: "failed", error: "undelivered")
      audit = CrossTenant::AuditTrail.events_for(acme).map { |e| [ e.action, e.after.to_s ] }
      expect(audit.map(&:first)).to include("notification.queued", "notification.sent", "notification.failed")
      expect(audit.map(&:last).join).not_to include("41791234567")
    end
  end

  describe "rappel de la veille (VIS-14) au choix du visiteur" do
    def run(now) = with_tenant(acme) { VisitReminder.run!(now: now) }

    it "envoie le rappel par SMS au lieu de l'e-mail quand le visiteur l'a choisi, par e-mail sinon" do
      chosen = participation!
      participation!(sms: false)
      expect(run(zone.local(2026, 11, 12, 18, 0))).to eq(2)
      expect(sms_rows.map(&:visit_id)).to eq([ chosen.visit_id ])
      emails = with_tenant(acme) { Notification.where(template: "visitor_mailer.reminder").pluck(:visit_id) }
      expect(emails).not_to include(chosen.visit_id)
      deliver_all
      expect(Seuil::Adapters::Sms::Fake.deliveries.sole[:body]).to start_with("Rappel")
    end

    it "jamais par SMS pour une visite de groupe ; repasse à l'e-mail quand le quota SMS est atteint, sans réessayer sans adresse" do
      group = with_tenant(acme) { create(:visitor_type, :group, group_visit: true) }
      participation!(type: group)
      stub_const("Notifier::DAILY_SMS_MAX", 0)
      participation!
      no_email = participation!(email: nil)
      expect(run(zone.local(2026, 11, 12, 18, 0))).to eq(2) # groupe et quota → e-mail ; sans adresse et sans quota → rien
      expect(sms_rows).to be_empty
      # Revue du 13/11 (LOW) : abandonné pour cette visite, jamais un nouvel essai toutes les 15 minutes.
      expect(with_tenant(acme) { no_email.reload.reminded_at }).to be_present
      stub_const("Notifier::DAILY_SMS_MAX", 300)
      expect(run(zone.local(2026, 11, 12, 19, 0))).to eq(0)
    end
  end

  describe "Wi-Fi invité (NOT-03) au choix du visiteur" do
    let(:type) { with_tenant(acme) { create(:visitor_type, send_wifi: true) } }

    before do
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
      st = site.site_tenant_for(acme)
      st.update!(settings: st.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Invites",
                 wifi_passphrase: "Phrase-du-Jour-26", wifi_passphrase_updated_at: Time.current)
    end

    it "remet l'accès par SMS au visiteur qui l'a choisi, sinon par e-mail", :midday do
      chosen = participation!(type: type, at: Time.current, created: nil)
      other = participation!(type: type, sms: false, at: Time.current, created: nil)
      records = [ chosen, other ].map do |p|
        with_tenant(acme) { GuestWifi.issue!(create(:check_in, visit: p.visit, visitor: p.visitor, site: site)) }
      end
      expect(records.map(&:delivery)).to eq(%w[sms email])
      expect(sms_rows.map(&:template)).to eq([ "sms.wifi" ])
      deliver_all
      expect(Seuil::Adapters::Sms::Fake.deliveries.sole[:body]).to include("Acme-Invites", "Phrase-du-Jour-26")
    end
  end

  # G5 Axionyx du 14/11 09h13 : en production, un SMS simulé ou non relié n'est jamais « envoyé » ; le rappel part par
  # e-mail et une ligne déjà en file échoue.
  describe "jamais d'envoi simulé en production" do
    before { allow(Rails.env).to receive(:production?).and_return(true) }

    it "envoie le rappel par e-mail au visiteur qui a choisi le SMS, et fait échouer un SMS en file, crédit rendu" do
      chosen = participation!
      expect(with_tenant(acme) { VisitReminder.run!(now: zone.local(2026, 11, 12, 18, 0)) }).to eq(1)
      expect(sms_rows).to be_empty
      expect(with_tenant(acme) { Notification.where(template: "visitor_mailer.reminder").pluck(:visit_id) }).to eq([ chosen.visit_id ])
      queued = with_tenant(acme) do
        Notification.create!(channel: "sms", recipient: "+41791234567", template: "sms.visit_reminder", locale: "fr", visit: chosen.visit, status: "queued")
      end
      with_tenant(acme) { SmsDeliveryJob.perform_now(queued, { visit_visitor: chosen }) }
      expect(queued.reload).to have_attributes(status: "failed", error: "sms_unlinked")
      expect(Seuil::Adapters::Sms::Fake.deliveries).to be_empty
    end
  end

  # Revue review_13c7101 (LOW) : une mise en file refusée ne laisse pas de ligne « queued » orpheline.
  it "passe la ligne en « failed », journalisée, quand la mise en file du SMS est refusée, et laisse remonter l'erreur" do
    participation = participation!
    allow(SmsDeliveryJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError, "file indisponible")
    with_tenant(acme) do
      expect do
        described_class.sms(template: "sms.visit_reminder", to: "079 123 45 67", locale: "fr", visit: participation.visit,
                            params: { visit_visitor: participation })
      end.to raise_error(ActiveJob::EnqueueError)
      expect(Notification.where(channel: "sms").pluck(:status)).to eq(%w[failed])
      expect(AuditEvent.where(action: "notification.failed").last.after_data).to include("reason" => "enqueue_failed")
      expect([ SmsCredits.used(:platform, 0, Date.current), SmsCredits.used(:tenant, acme.id, Date.current) ]).to eq([ 0, 0 ]) # crédit rendu (revue 3b9141e)
    end
  end
end
