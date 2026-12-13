# frozen_string_literal: true

require "rails_helper"

# Wi-Fi invité (NOT-03, INT-04) avec l'adaptateur par défaut « DailyPassphrase » (Q2) ; tests négatifs du plan §4.5.
RSpec.describe GuestWifi, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:visitor_type) { with_tenant(acme) { create(:visitor_type, send_wifi: true) } }

  def check_in!(email: "lise@atome.example", type: visitor_type, participants: 1)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: Time.current, duration_min: 120, participants_count: participants)
      create(:check_in, visit: visit, site: site, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner", email: email))
    end
  end

  def jobs(name) = SolidQueue::Job.where(class_name: name, finished_at: nil)

  # :midday (spec/support) pour l'exemple qui compare l'échéance à la fin de visite : une visite de 2 h lancée après
  # 22 h finirait après minuit, alors que l'accès du jour s'arrête à 23 h 59 (G5 de contrôle PC2).

  before do
    # Adaptateur par défaut du produit (Q2), quel que soit le .env de la machine de test.
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    site_tenant.update!(settings: site_tenant.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme;Guest",
                        wifi_passphrase: %(C"ab\\ane-du-Jour-26), wifi_passphrase_updated_at: Time.current)
  end

  after { SolidQueue::Job.where(class_name: %w[WifiCredentialJob WifiRevokeJob NotificationDeliveryJob]).delete_all }

  it "crée l'identifiant en job, l'envoie par e-mail au visiteur qui a une adresse, sans mot de passe au journal", :midday do
    check_in = check_in!
    with_tenant(acme) { ArrivalRecorder.after_arrival!(check_in) }
    expect(jobs("WifiCredentialJob").count).to eq(1)
    record = with_tenant(acme) { described_class.issue!(check_in) }
    expect(record).to have_attributes(ssid: "Acme;Guest", delivery: "email", adapter: "daily_passphrase", sent_at: be_present)
    expect(record.valid_until).to be_within(1.second).of(check_in.visit.ends_at)
    expect(with_tenant(acme) { Notification.where(template: "visitor_mailer.wifi").pluck(:recipient) }).to eq([ "lise@atome.example" ])
    raw = WifiCredential.connection.select_value("SELECT password FROM wifi_credentials WHERE id = #{record.id}")
    expect(raw).not_to include("Jour")
    audit = CrossTenant::AuditTrail.events_for(acme).map { |e| [ e.after, e.before ] }.flatten.compact.join
    expect(audit).not_to include("Jour")
    expect(with_tenant(acme) { described_class.issue!(check_in) }).to eq(record) # un seul identifiant par passage
  end

  it "prévoit l'affichage à l'écran pour un visiteur sans adresse, jamais après un envoi par e-mail" do
    screen = check_in!(email: nil)
    record = with_tenant(acme) { described_class.issue!(screen) }
    expect(record.delivery).to eq("screen")
    expect(with_tenant(acme) { described_class.displayable(screen.reload) }).to eq(record)
    emailed = check_in!
    with_tenant(acme) { described_class.issue!(emailed) }
    expect(with_tenant(acme) { described_class.displayable(emailed.reload) }).to be_nil
  end

  it "ne remet rien pour un groupe, un type sans Wi-Fi ou un site sans Wi-Fi invité" do
    group = with_tenant(acme) { create(:visitor_type, :group, send_wifi: true, group_visit: true) }
    no_wifi = with_tenant(acme) { create(:visitor_type, send_wifi: false) }
    candidates = [ check_in!(type: group), check_in!(participants: 3), check_in!(type: no_wifi) ]
    expect(with_tenant(acme) { candidates.map { |c| described_class.eligible?(c) } }).to eq([ false, false, false ])
    site_tenant.update!(settings: site_tenant.site_settings.merge(wifi_enabled: false).to_h)
    expect(with_tenant(acme) { described_class.eligible?(check_in!.reload) }).to be(false)
  end

  it "annonce l'envoi au kiosque seulement pour un système réel, jamais pour une simulation (KIO-06)" do
    check_in = check_in!
    expect(with_tenant(acme) { described_class.announcement(check_in) }).to eq("email")
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:wifi, tenant: acme, site_tenant: anything).and_return(Seuil::Adapters::Wifi::Fake.new)
    expect(with_tenant(acme) { described_class.announcement(check_in) }).to be_nil
  end

  # Audit neutre du 26/11 (NOT-07 sur la démo) : un accès Wi-Fi remis par SMS SIMULÉ ne s'annonce jamais « envoyé par SMS ».
  it "annonce « SMS simulé » à la borne sur l'instance de démonstration, jamais « envoyé par SMS »" do
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Seuil::Demo).to receive_messages(enabled?: true, verified?: true)
    check_in = check_in!
    with_tenant(acme) do
      VisitVisitor.create!(visit: check_in.visit, visitor: check_in.visitor, sms_opt_in: true, sms_phone: "+41791234567")
      expect(described_class.announcement(check_in)).to eq("sms_simulated")
    end
  end

  # Exigences couvertes : INT-04. Audit neutre du 26/11 (ROUGE INT-04) : la démo n'avait aucun contrôleur simulé ; l'accès
  # valait la journée et la révocation au départ était « effective : false ». Contrôleur simulé : fin de visite et
  # révocation effective, e-mail qui dit « simulé ».
  it "contrôleur simulé : accès limité à la fin de la visite, retiré au départ, e-mail marqué « simulé »", :midday do
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("fake")
    check_in = check_in!
    record = with_tenant(acme) { described_class.issue!(check_in) }
    expect(record.valid_until).to be_within(1.second).of(check_in.visit.ends_at)
    run = ->(name) { jobs(name).each { |j| ActiveJob::Base.execute(j.arguments) && j.update!(finished_at: Time.current) } }
    run.call("NotificationDeliveryJob")
    mail = ActionMailer::Base.deliveries.last
    expect(mail.text_part.decoded).to include("contrôleur Wi-Fi SIMULÉ")
    with_tenant(acme) { described_class.revoke!(check_in) }
    event = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "wifi.revoked" }
    expect(event.after_data).to include("effective" => true, "adapter" => "fake")
  end

  it "marque l'identifiant révoqué au départ, et dit que la phrase du site ne peut pas l'être (effective: false)" do
    check_in = check_in!
    with_tenant(acme) { described_class.issue!(check_in) }
    check_in.update!(left_at: 1.minute.from_now)
    with_tenant(acme) { ArrivalRecorder.after_departure!(check_in) }
    expect(jobs("WifiRevokeJob").count).to eq(1)
    record = with_tenant(acme) { described_class.revoke!(check_in) }
    expect(record.revoked_at).to be_present
    revoked = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "wifi.revoked" }
    expect(revoked.after_data).to eq("adapter" => "daily_passphrase", "effective" => false)
  end

  it "n'empêche jamais l'arrivée quand le Wi-Fi n'est pas configuré : l'échec est journalisé" do
    site_tenant.update!(wifi_passphrase: nil)
    check_in = check_in!
    with_tenant(acme) { WifiCredentialJob.perform_now(check_in) }
    expect(with_tenant(acme) { check_in.reload.wifi_credential }).to be_nil
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("wifi.failed")
  end

  describe "quota d'e-mails Wi-Fi (G5 PC2, LOW)" do
    it "a son propre plafond : les e-mails Wi-Fi n'entament pas le quota des invitations" do
      stub_const("Notifier::DAILY_WIFI_EMAILS_MAX", 1)
      with_tenant(acme) { described_class.issue!(check_in!) }
      expect(with_tenant(acme) { Notifier.quota_available?(kind: :invitation) }).to be(true)
      expect(with_tenant(acme) { Notifier.quota_available?(kind: :wifi) }).to be(false)
    end

    it "passe à l'écran quand le quota est atteint, journalisé, au lieu de mourir en silence" do
      stub_const("Notifier::DAILY_WIFI_EMAILS_MAX", 0)
      check_in = check_in!
      expect(with_tenant(acme) { described_class.announcement(check_in) }).to eq("screen")
      record = with_tenant(acme) { described_class.issue!(check_in) }
      expect(record.delivery).to eq("screen")
      allow(Notifier).to receive(:quota_available?).and_return(true) # quota libre à l'annonce, épuisé à l'envoi
      racing = check_in!
      allow(Notifier).to receive(:email).and_raise(Notifier::QuotaReached)
      raced = with_tenant(acme) { described_class.issue!(racing) }
      expect([ raced.delivery, raced.sent_at ]).to eq([ "screen", nil ])
      expect(CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "wifi.failed" }.map(&:after_data)).to include("reason" => "quota")
    end
  end

  describe "phrase du jour (G5 PC2, MEDIUM 3)" do
    it "ne remet jamais une phrase saisie un autre jour : arrivée enregistrée, Wi-Fi non remis, échec journalisé" do
      site_tenant.update_columns(wifi_passphrase_updated_at: 1.day.ago) # rubocop:disable Rails/SkipsModelValidations -- phrase de la veille
      check_in = check_in!
      with_tenant(acme) { WifiCredentialJob.perform_now(check_in) }
      expect(with_tenant(acme) { check_in.reload.wifi_credential }).to be_nil
      failed = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "wifi.failed" }
      expect(failed.after_data).to eq("reason" => "StalePassphrase")
    end

    it "n'annonce rien au récapitulatif quand la phrase du jour manque (aucun identifiant ne suivra)" do
      site_tenant.update_columns(wifi_passphrase_updated_at: 1.day.ago) # rubocop:disable Rails/SkipsModelValidations
      expect(with_tenant(acme) { described_class.announcement(check_in!) }).to be_nil
    end

    it "borne l'échéance remise au visiteur à la fin de la journée de la phrase (heure du site)" do
      evening = Time.find_zone(site.time_zone).parse("2026-10-23 22:00")
      travel_to(evening) do
        site_tenant.update_columns(wifi_passphrase_updated_at: evening.change(hour: 7)) # rubocop:disable Rails/SkipsModelValidations
        check_in = check_in!
        check_in.visit.update!(duration_min: 600) # la visite déborde sur le lendemain
        record = with_tenant(acme) { described_class.issue!(check_in) }
        expect(record.valid_until).to eq(evening.end_of_day.change(usec: 999_999))
      end
    end
  end

  it "supprime l'identifiant 24 h après sa fin de validité (WifiPurgeJob)" do
    record = with_tenant(acme) { described_class.issue!(check_in!) }
    WifiPurgeJob.perform_now(now: record.valid_until + 23.hours)
    expect(with_tenant(acme) { WifiCredential.exists?(record.id) }).to be(true)
    WifiPurgeJob.perform_now(now: record.valid_until + 25.hours)
    expect(with_tenant(acme) { WifiCredential.exists?(record.id) }).to be(false)
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("wifi.purged")
  end

  it "purge aussi les identifiants d'une entité désactivée (G5 PC2, MEDIUM 4)" do
    record = with_tenant(acme) { described_class.issue!(check_in!) }
    acme.update!(active: false)
    WifiPurgeJob.perform_now(now: record.valid_until + 25.hours)
    expect(with_tenant(acme) { WifiCredential.exists?(record.id) }).to be(false)
  end
end
