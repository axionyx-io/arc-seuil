# frozen_string_literal: true

require "rails_helper"

# Cycle de vie du badge (REC-05, REC-06) avec le simulateur de contrôle d'accès ; tests négatifs du plan §4.5.
RSpec.describe BadgeLifecycle, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:fake) { Seuil::Adapters::AccessControl::Fake.new }
  let(:contractor) { with_tenant(acme) { create(:visitor_type, :contractor) } }
  let(:visitor_type) { contractor }

  def enable_access_control!(margin: 30)
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, badge_margin_min: margin).to_h)
  end

  def arrival!(type: visitor_type, at: Time.current, duration: 60, participants: 1)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: at, duration_min: duration, status: "arrived",
                             participants_count: participants)
      create(:check_in, visit: visit, site: site, arrived_at: at, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner"))
    end
  end

  def sync_jobs = SolidQueue::Job.where(class_name: "BadgeSyncJob", finished_at: nil)

  def actions = CrossTenant::AuditTrail.events_for(acme).map(&:action)

  before { enable_access_control! }
  after { sync_jobs.delete_all }

  it "émet automatiquement, en job, un badge du profil du type, puis le désactive au départ" do
    check_in = arrival!
    badge = with_tenant(acme) { described_class.auto_issue!(check_in) }
    expect([ badge.sync_state, badge.access_profile, badge.adapter ]).to eq(%w[pending contractor fake])
    expect([ fake.calls, sync_jobs.count ]).to eq([ [], 1 ]) # aucun appel pendant la requête de l'arrivée : un job
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
    expect(badge.reload).to have_attributes(sync_state: "issued", external_ref: start_with("B-"))
    expect(fake.status(Seuil::Adapters::AccessControl::BadgeRef.new(external_ref: badge.external_ref, access_profile: nil, issued_at: nil, status: nil))).to be_active

    with_tenant(acme) do
      ArrivalRecorder.depart!(check_in.lock!, origin: "desk")
      ArrivalRecorder.after_departure!(check_in)
      described_class.sync!(badge, adapter: fake)
    end
    expect(badge.reload).to have_attributes(sync_state: "deactivated", revoke_reason: "departure")
    expect(fake.badges.fetch(badge.external_ref).status).to eq("revoked")
    expect(actions).to include("badge.requested", "badge.issued", "badge.revoked")
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:after).compact.join).not_to include("Meitner", "Lise")
  end

  it "n'émet rien si le site n'a pas le contrôle d'accès, si le type n'a pas de profil, ni pour un groupe" do
    plain = with_tenant(acme) { create(:visitor_type) }
    expect(with_tenant(acme) { described_class.auto_issue!(arrival!(type: plain)) }).to be_nil
    expect(with_tenant(acme) { described_class.auto_issue!(arrival!(participants: 5)) }).to be_nil
    site.site_tenant_for(acme).update!(settings: site.site_tenant_for(acme).site_settings.merge(access_control: false).to_h)
    expect(with_tenant(acme) { described_class.auto_issue!(arrival!) }).to be_nil
    expect(with_tenant(acme) { Badge.count }).to eq(0)
  end

  it "fixe l'échéance à la fin prévue plus la marge du site, jamais au-delà de 23 h 59 du jour (Q-L2-6)" do
    morning = Time.find_zone("Europe/Zurich").local(2026, 10, 23, 9, 0)
    travel_to(morning) do
      badge = with_tenant(acme) { described_class.issue!(arrival!(at: morning, duration: 120)) }
      expect(badge.valid_until).to eq(morning + 150.minutes)
      late = with_tenant(acme) { described_class.issue!(arrival!(at: morning.change(hour: 23), duration: 120)) }
      expect(late.valid_until.in_time_zone("Europe/Zurich").strftime("%H:%M")).to eq("23:59")
    end
  end

  it "met en file de reprise une panne, relance avec un délai croissant, puis émet (INT-02)" do
    badge = with_tenant(acme) { described_class.issue!(arrival!) }
    fake.fail_next!(2)
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
    expect(badge.reload).to have_attributes(sync_state: "failed", attempts: 1, sync_error: "Unavailable")
    expect(badge.next_attempt_at).to be_within(2.seconds).of(1.minute.from_now)
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) } # trop tôt : attend sa relance
    expect(badge.reload.attempts).to eq(1)
    travel 61.seconds
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
    expect(badge.reload).to have_attributes(sync_state: "failed", attempts: 2)
    expect(badge.next_attempt_at).to be_within(2.seconds).of(2.minutes.from_now)
    travel 121.seconds
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
    expect(badge.reload.sync_state).to eq("issued")
    expect(actions.count("badge.failed")).to eq(1) # une trace au premier échec, pas une par relance
  end

  it "abandonne une émission en échec depuis 24 h et alerte la réception" do
    badge = with_tenant(acme) { described_class.issue!(arrival!) }
    badge.update!(sync_state: "failed", attempts: 20, failing_since: 25.hours.ago, next_attempt_at: 1.minute.ago)
    fake.fail_next!
    sync_jobs.delete_all
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
    expect(badge.reload).to have_attributes(sync_state: "failed", next_attempt_at: nil)
    expect(badge.alerted_at).to be_present
    expect(sync_jobs.count).to eq(0)
    failed = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "badge.failed" }
    expect(failed.after_data).to include("operation" => "issue", "alert" => true)
  end

  it "n'abandonne JAMAIS une désactivation en échec : relance horaire et alerte après 24 h (§4.5)" do
    badge = with_tenant(acme) { described_class.issue!(arrival!) }
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
    with_tenant(acme) { described_class.request_revoke!(badge, reason: "manual") }
    badge.update!(attempts: 30, failing_since: 25.hours.ago)
    fake.fail_next!
    sync_jobs.delete_all
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
    expect(badge.reload).to have_attributes(sync_state: "deactivating", alerted_at: be_present)
    expect(badge.next_attempt_at).to be_within(2.seconds).of(60.minutes.from_now)
    expect(sync_jobs.count).to eq(1)
    expect(badge).to be_possibly_active
  end

  it "clôt sans appel un badge jamais émis et retire aussitôt un badge émis après le départ" do
    pending = with_tenant(acme) { described_class.issue!(arrival!) }
    with_tenant(acme) { described_class.request_revoke!(pending, reason: "departure") }
    expect(pending.reload.sync_state).to eq("deactivated")
    expect(fake.calls).to be_empty

    check_in = arrival!
    racing = with_tenant(acme) { described_class.issue!(check_in) }
    check_in.update!(left_at: Time.current) # départ pendant l'émission
    with_tenant(acme) { described_class.sync!(racing, adapter: fake) }
    expect(racing.reload).to have_attributes(sync_state: "deactivating", revoke_reason: "departure")
  end

  it "n'émet qu'une fois même si deux jobs du même badge s'exécutent (relance et filet)" do
    badge = with_tenant(acme) { described_class.issue!(arrival!) }
    2.times { with_tenant(acme) { described_class.sync!(Badge.find(badge.id), adapter: fake) } }
    expect(fake.calls.count([ :issue_badge ])).to eq(1) # une entrée par appel au simulateur
  end

  it "désactive à échéance toutes les 5 minutes (BadgeExpiryJob) et relance les reprises dues" do
    badge = with_tenant(acme) { described_class.issue!(arrival!) }
    with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
    sync_jobs.delete_all
    travel_to(badge.valid_until + 1.minute) { BadgeExpiryJob.perform_now }
    expect(badge.reload).to have_attributes(sync_state: "deactivating", revoke_reason: "expired")
    expect(sync_jobs.count).to eq(1)
    expect(YAML.load_file(Rails.root.join("config/recurring.yml")).dig("production", "badge_expiry", "schedule")).to eq("every 5 minutes")
  end

  it "refuse un second badge actif, un passage terminé et l'absence de tout profil" do
    check_in = arrival!
    with_tenant(acme) { described_class.issue!(check_in) }
    expect { with_tenant(acme) { described_class.issue!(check_in) } }.to raise_error(ArgumentError, "badge déjà émis")
    plain = with_tenant(acme) { create(:visitor_type) }
    expect { with_tenant(acme) { described_class.issue!(arrival!(type: plain)) } }.to raise_error(ArgumentError, "aucun profil d'accès")
    check_in.update!(left_at: Time.current)
    expect { with_tenant(acme) { described_class.issue!(check_in) } }.to raise_error(ArgumentError, "passage terminé")
  end

  describe "retrait qui ne meurt jamais en silence (G5 PC2, HIGH)" do
    let(:badge) do
      with_tenant(acme) { described_class.issue!(arrival!) }.tap { |b| with_tenant(acme) { described_class.sync!(b, adapter: fake) } }
    end

    it "consigne et relance une erreur hors Base::Error (délai réseau non prévu) pendant le retrait" do
      with_tenant(acme) { described_class.request_revoke!(badge, reason: "departure") }
      broken = Seuil::Adapters::AccessControl::Fake.new
      allow(broken).to receive(:revoke_badge).and_raise(Errno::ETIMEDOUT)
      sync_jobs.delete_all
      with_tenant(acme) { described_class.sync!(badge, adapter: broken) }
      expect(badge.reload).to have_attributes(sync_state: "deactivating", attempts: 1, sync_error: "ETIMEDOUT")
      expect(badge.next_attempt_at).to be_within(2.seconds).of(1.minute.from_now)
      expect(sync_jobs.count).to eq(1)
      expect(CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "badge.failed" }.after_data).to include("operation" => "revoke")
    end

    it "consigne aussi un adaptateur mal configuré (erreur levée avant tout appel)" do
      with_tenant(acme) { described_class.request_revoke!(badge, reason: "manual") }
      allow(Seuil::Adapters).to receive(:for).and_raise(ArgumentError, "EXOS_BASE_URL manquant")
      with_tenant(acme) { described_class.sync!(badge) }
      expect(badge.reload).to have_attributes(sync_state: "deactivating", sync_error: "ArgumentError")
    end

    it "date chaque retrait demandé : le filet le relance même si sa mise en file s'est perdue" do
      with_tenant(acme) { described_class.request_revoke!(badge, reason: "departure") }
      expect(badge.reload.next_attempt_at).to be_within(2.seconds).of(Time.current)
      badge.update_columns(next_attempt_at: nil) # rubocop:disable Rails/SkipsModelValidations -- donnée ancienne, file perdue
      sync_jobs.delete_all
      BadgeExpiryJob.perform_now
      expect(sync_jobs.count).to eq(1)
    end

    it "retire aussi les badges échus d'une entité désactivée" do
      expiry = badge.valid_until
      sync_jobs.delete_all
      acme.update!(active: false)
      travel_to(expiry + 1.minute) { BadgeExpiryJob.perform_now }
      expect(badge.reload.sync_state).to eq("deactivating")
      expect(sync_jobs.count).to eq(1)
    end

    it "retire le badge dans le système qui l'a émis, même si l'adaptateur configuré a changé depuis (LOW)" do
      badge
      allow(Seuil::Adapters).to receive(:for).and_call_original
      with_tenant(acme) do
        described_class.request_revoke!(badge, reason: "departure")
        described_class.sync!(badge)
      end
      expect(Seuil::Adapters).to have_received(:for).with(:access_control, name: "fake", tenant: acme)
      expect(badge.reload.sync_state).to eq("deactivated")
    end

    it "alerte la réception dès le premier échec du retrait" do
      with_tenant(acme) { described_class.request_revoke!(badge, reason: "departure") }
      fake.fail_next!
      with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
      expect(badge.reload.alerted_at).to be_present
    end
  end

  describe "adaptateur mal configuré à l'arrivée (G5 de contrôle PC2, MEDIUM 2)" do
    before do
      allow(Seuil::Adapters).to receive(:for).and_call_original
      allow(Seuil::Adapters).to receive(:for).with(:access_control, tenant: acme).and_raise(URI::InvalidURIError, "bad URI")
      allow(Seuil::Adapters).to receive(:name_for).and_call_original
      allow(Seuil::Adapters).to receive(:name_for).with(:access_control, tenant: acme).and_return("exos")
    end

    it "crée le badge en attente, puis l'échec du job est audité et relancé ; l'arrivée et le Wi-Fi continuent" do
      check_in = arrival!
      st = site.site_tenant_for(acme)
      st.update!(settings: st.site_settings.merge(wifi_enabled: true).to_h)
      with_tenant(acme) { visitor_type.update!(send_wifi: true) }
      expect { with_tenant(acme) { ArrivalRecorder.after_arrival!(check_in) } }.not_to raise_error
      badge = with_tenant(acme) { Badge.find_by!(check_in: check_in) }
      expect([ badge.sync_state, badge.adapter ]).to eq(%w[pending exos])
      expect(SolidQueue::Job.where(class_name: "WifiCredentialJob", finished_at: nil).count).to eq(1)
      allow(Seuil::Adapters).to receive(:for).with(:access_control, name: "exos", tenant: acme).and_raise(URI::InvalidURIError)
      with_tenant(acme) { described_class.sync!(badge) }
      expect(badge.reload).to have_attributes(sync_state: "failed", sync_error: "InvalidURIError")
      expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("badge.failed")
    ensure
      SolidQueue::Job.where(class_name: %w[WifiCredentialJob NotificationDeliveryJob]).delete_all
    end

    it "n'est jamais cassée par l'audit qui échoue lui-même, ni par un e-mail à l'hôte impossible" do
      allow(described_class).to receive(:auto_issue!).and_raise(ArgumentError)
      allow(Notifier).to receive(:email).and_raise(Notifier::QuotaReached)
      allow(Seuil::Audit).to receive(:record).and_call_original
      allow(Seuil::Audit).to receive(:record).with("badge.failed", anything).and_raise(RuntimeError, "verrou du journal d'audit indisponible")
      allow(GuestWifi).to receive(:after_arrival!)
      expect { with_tenant(acme) { ArrivalRecorder.after_arrival!(arrival!) } }.not_to raise_error
      expect(GuestWifi).to have_received(:after_arrival!)
    end

    it "met le badge en alerte quand son retrait au départ échoue avant même la file" do
      check_in = arrival!
      badge = with_tenant(acme) { described_class.issue!(check_in) }
      allow(described_class).to receive(:on_departure!).and_raise(ActiveRecord::StatementInvalid)
      with_tenant(acme) { ArrivalRecorder.after_departure!(check_in) }
      expect(badge.reload.alerted_at).to be_present
    end

    it "isole aussi une erreur imprévue d'un effet : les suivants s'exécutent et l'échec est audité" do
      allow(described_class).to receive(:auto_issue!).and_raise(ArgumentError, "EXOS_BASE_URL : HTTPS exigé")
      allow(GuestWifi).to receive(:after_arrival!)
      check_in = arrival!
      expect { with_tenant(acme) { ArrivalRecorder.after_arrival!(check_in) } }.not_to raise_error
      expect(GuestWifi).to have_received(:after_arrival!)
      failed = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "badge.failed" }
      expect(failed.after_data).to eq("operation" => "issue", "reason" => "ArgumentError", "stage" => "arrival")
    ensure
      SolidQueue::Job.where(class_name: "NotificationDeliveryJob").delete_all
    end
  end

  describe "tests négatifs du plan §4.5 (G5 de contrôle PC2)" do
    it "un exercice d'évacuation et son appel nominal n'appellent pas le contrôle d'accès ni ne touchent aux badges" do
      check_in = arrival!
      badge = with_tenant(acme) { described_class.issue!(check_in) }
      with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
      calls = fake.calls.dup
      allow(Seuil::Adapters).to receive(:for).and_call_original
      with_tenant(acme) do
        drill = create(:evacuation, site: site, drill: true)
        create(:roll_call_mark, evacuation: drill, check_in: check_in, assembly_point: "parking")
        drill.update!(ended_at: Time.current)
      end
      expect(Seuil::Adapters).not_to have_received(:for).with(:access_control, anything)
      expect(fake.calls).to eq(calls)
      expect(badge.reload.sync_state).to eq("issued")
    end

    it "une erreur pendant la consignation elle-même laisse le retrait daté : le filet le relance" do
      badge = with_tenant(acme) { described_class.issue!(arrival!) }
      with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
      with_tenant(acme) { described_class.request_revoke!(badge, reason: "departure") }
      fake.fail_next!
      allow(described_class).to receive(:failed!).and_raise(ActiveRecord::ConnectionNotEstablished)
      expect { with_tenant(acme) { described_class.sync!(badge, adapter: fake) } }.to raise_error(ActiveRecord::ConnectionNotEstablished)
      expect(badge.reload).to have_attributes(sync_state: "deactivating", next_attempt_at: be_present)
      sync_jobs.delete_all
      travel 1.minute
      BadgeExpiryJob.perform_now
      expect(sync_jobs.count).to eq(1)
    end
  end

  describe "consignation hors transaction (G5 de contrôle PC2, LOW)" do
    it "ne recrée jamais la personne côté contrôle d'accès quand l'émission échoue après sa création" do
      badge = with_tenant(acme) { described_class.issue!(arrival!) }
      allow(fake).to receive(:issue_badge).and_raise(Seuil::Adapters::AccessControl::Base::Unavailable)
      with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
      expect(badge.reload).to have_attributes(sync_state: "failed", person_ref: start_with("P-"))
      allow(fake).to receive(:issue_badge).and_call_original
      travel 61.seconds
      with_tenant(acme) { described_class.sync!(badge, adapter: fake) }
      expect(badge.reload.sync_state).to eq("issued")
      expect(fake.calls.count([ :create_person ])).to eq(1)
    end

    it "relance tel quel un interblocage MySQL (reprise d'ApplicationJob), sans le consigner comme échec" do
      badge = with_tenant(acme) { described_class.issue!(arrival!) }
      allow(fake).to receive(:create_person).and_raise(ActiveRecord::Deadlocked)
      expect { with_tenant(acme) { described_class.sync!(badge, adapter: fake) } }.to raise_error(ActiveRecord::Deadlocked)
      expect(badge.reload).to have_attributes(sync_state: "pending", attempts: 0)
    end
  end
end
