# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07, INT-12, INT-03 (ordre d'Axionyx du 28/11, lot C). Le chemin RÉEL du relais
# arc-notifications n'avait jamais été appelé (WebMock seul). Ici, pas de WebMock sur l'appel : un serveur HTTPS local
# (FakeArcNotificationsServer) reproduit le contrat documenté de l'API (en-têtes, clé, idempotence, codes d'erreur), et le
# relais passe par sa vraie pile (Seuil::Http, Net::HTTP, TLS vérifié contre un certificat de confiance posé pour
# l'exemple). L'envoi réel de contrôle se fait par le relais de contrôle de la recette (jamais en CI).
RSpec.describe DemoSmsRelayJob, :roles do
  let(:server) { FakeArcNotificationsServer.new.start }
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Acme — Lausanne", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:settings) do
    { allowlist: [ "equipe@acme.example" ], daily_max: 30, url: server.base_url, api_key: "ank_free_cle_de_test", token: "", mailbox: "sms-demo@demo.invalid" }
  end

  around do |example|
    WebMock.allow_net_connect!
    example.run
  ensure
    WebMock.disable_net_connect!(allow_localhost: true, allow: [ "127.0.0.1", "localhost" ])
    server.stop
  end

  before do
    stub_const("OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE", server.trusted_store)
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("demo_email")
    allow(DemoSms).to receive(:settings).and_return(settings)
  end

  after { SolidQueue::Job.where(class_name: %w[SmsDeliveryJob NotificationDeliveryJob DemoSmsRelayJob]).delete_all }

  def remind!(email: "equipe@acme.example")
    participation = with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.from_now)
      create(:visit_visitor, visit: visit, sms_opt_in: true, visitor: create(:visitor, last_name: "Curie", email: email, phone: "079 123 45 67"))
    end
    with_tenant(acme) do
      Notifier.sms(template: "sms.visit_reminder", to: "079 123 45 67", locale: "fr", visit: participation.visit, params: { visit_visitor: participation })
    end
  end

  def run_jobs
    5.times do
      pending = SolidQueue::Job.where(class_name: %w[SmsDeliveryJob NotificationDeliveryJob DemoSmsRelayJob], finished_at: nil).order(:id).to_a
      break if pending.empty?

      pending.each { |job| job.update!(finished_at: Time.current) && ActiveJob::Base.execute(job.arguments) }
    end
  end

  def sms_row = with_tenant(acme) { Notification.where(channel: "sms").order(:id).last }

  it "envoie par la vraie pile HTTPS : en-têtes, clé dédiée, clé d'idempotence ASCII, corps JSON ; « relayed »" do
    remind!
    run_jobs
    expect(sms_row.demo_relay).to eq("relayed")
    request = server.requests.sole
    expect(request.headers).to include("content-type" => "application/json", "accept" => "application/json", "x-api-key" => "ank_free_cle_de_test")
    expect(request.headers).not_to have_key("x-arc-notifications-token")
    expect(request.headers["x-idempotency-key"]).to match(/\Aseuil-demo-sms-\d+-\d+\z/)
    body = JSON.parse(request.body)
    expect(body).to include("channel" => "email", "to" => [ "equipe@acme.example" ], "subject" => "SMS (démonstration) — Rappel de visite")
    expect(body["body"]).to include("Démo\u00A0: ce SMS est remis par e-mail.")
    expect(server.sent.size).to eq(1)
  end

  it "idempotence : le même relais rejoué ne part qu'une fois (réclamation locale), et l'API dédoublonne la même clé" do
    remind!
    run_jobs
    row = sms_row
    with_tenant(acme) { described_class.perform_now(row) } # rejoué : déjà « relayed », aucune requête
    expect(server.requests.size).to eq(1)
    with_tenant(acme) { row.update!(demo_relay: "pending") } # même clé renvoyée au service
    with_tenant(acme) { described_class.perform_now(row) }
    expect(server.requests.size).to eq(2)
    expect(server.sent.size).to eq(1) # dédoublonné par l'API
    expect(row.reload.demo_relay).to eq("relayed")
  end

  {
    "clé refusée (401)" => [ ->(s) { s.api_key = "autre-cle" }, "failed_http_401" ],
    "quota de la clé épuisé (402)" => [ ->(s) { s.quota = 0 }, "failed_http_402" ]
  }.each do |name, (setup, code)|
    it "#{name} : ligne marquée #{code}, jamais la clé sur la ligne" do
      setup.call(server)
      remind!
      run_jobs
      expect(sms_row.demo_relay).to eq(code)
      expect(sms_row.attributes.values.join(" ")).not_to include("ank_free_cle_de_test")
      expect(ActionMailer::Base.deliveries.size).to eq(1) # la copie reste dans la boîte de démonstration
    end
  end

  it "canal autre que l'e-mail refusé par une clé « free » (403)" do
    result = described_class.post_email(email: "equipe@acme.example", subject: "s", body: "b", idempotency_key: "seuil-test-403",
                                        config: settings, channel: "sms")
    expect(result.verdict).to eq("failed_http_403")
  end

  it "délai de lecture dépassé : « failed_timeout », sans attendre plus que le délai réglé" do
    stub_const("DemoSmsRelayJob::READ_TIMEOUT", 0.5)
    server.delay = 2
    remind!
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    run_jobs
    expect(sms_row.demo_relay).to eq("failed_timeout")
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 2
  end

  it "certificat non reconnu : aucune donnée envoyée, « failed_network »" do
    stub_const("OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE", OpenSSL::X509::Store.new.tap(&:set_default_paths))
    remind!
    run_jobs
    expect(sms_row.demo_relay).to eq("failed_network")
    expect(server.requests).to be_empty
  end

  it "adresse hors de la liste blanche : rien n'atteint le serveur" do
    remind!(email: "marie@radium.example")
    run_jobs
    expect(sms_row.demo_relay).to eq("not_listed")
    expect(server.requests).to be_empty
    result = described_class.post_email(email: "marie@radium.example", subject: "s", body: "b", idempotency_key: "seuil-test", config: settings)
    expect(result).to have_attributes(verdict: "not_listed", http_status: nil)
    expect(server.requests).to be_empty
  end

  it "post_email rend le statut HTTP, la réponse (message_id, status, channel) et la durée, pour le script de recette" do
    result = described_class.post_email(email: "equipe@acme.example", subject: "Contrôle", body: "Texte", idempotency_key: "seuil-recette-1",
                                        config: settings)
    expect(result).to have_attributes(verdict: "relayed", http_status: 200)
    expect(result.payload).to include("message_id" => "m-1", "status" => "sent", "channel" => "email", "deduplicated" => false)
    expect(result.ms).to be >= 0
  end
end
