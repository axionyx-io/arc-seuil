# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : INT-12 (passerelle SMS paramétrable), CDC §3.2 l. 126 (envoi par le compte d'Axionyx par défaut,
# surcharge possible par entité ; envoi par le compte de l'éditeur, specs de surcharge), SECU-06 (changement
# journalisé sans le jeton), SECU-04 (identifiants chiffrés en base).
# Compte de passerelle propre à une entité.
RSpec.describe Seuil::Adapters::Sms::Gateway, ".tenant_options" do
  let!(:acme) { create(:tenant, :acme) }
  let!(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, tenants: [ acme, globex ]) }
  let(:platform) do
    { base_url: "https://sms.plateforme.example", account: "AC-AXIONYX", token: "jeton-plateforme", sender: "ArcSeuil",
      default_country_code: "41", timeout: 5, allowed_country_codes: %w[41], platform_daily_max: 1000 }
  end
  let(:own) { { "account" => "AC-ACME", "token" => "jeton-acme", "sender" => "+41215550000" } }

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:sms:credentials")
    allow(Seuil.config).to receive(:[]).and_call_original
    allow(Seuil.config).to receive(:[]).with(:sms_gateway).and_return(platform)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("gateway")
    stub_request(:post, %r{\Ahttps://sms\.plateforme\.example/2010-04-01/Accounts/[^/]+/Messages\.json\z})
      .to_return(status: 201, body: { sid: "SM1", status: "queued" }.to_json)
  end

  def run(task, *args, env: {})
    Rake::Task[task].reenable
    output = StringIO.new
    $stdout = output
    with_env(env) { Rake::Task[task].invoke(*args) }
    output.string
  ensure
    $stdout = STDOUT
  end

  def with_env(env)
    saved = env.keys.to_h { |k| [ k, ENV.fetch(k, nil) ] }
    env.each { |k, v| ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| ENV[k] = v }
  end

  def evacuation_sms(tenant)
    with_tenant(tenant) do
      notification = Notification.create!(channel: "sms", recipient: "+41791234567", template: "sms.evacuation", locale: "fr", status: "queued")
      SmsDeliveryJob.perform_now(notification, { site: site })
      notification.reload
    end
  end

  it "envoie les SMS d'Acme par son propre compte et ceux de Globex par le compte de la plateforme" do
    run("seuil:sms:credentials", "acme", env: { "SMS_TENANT_ACCOUNT" => "AC-ACME", "SMS_TENANT_TOKEN" => "jeton-acme", "SMS_TENANT_SENDER" => "+41215550000" })
    expect([ evacuation_sms(acme).status, evacuation_sms(globex).status ]).to eq(%w[sent sent])
    expect(a_request(:post, "https://sms.plateforme.example/2010-04-01/Accounts/AC-ACME/Messages.json")
             .with(basic_auth: %w[AC-ACME jeton-acme], body: hash_including("From" => "+41215550000"))).to have_been_made.once
    expect(a_request(:post, "https://sms.plateforme.example/2010-04-01/Accounts/AC-AXIONYX/Messages.json")
             .with(basic_auth: %w[AC-AXIONYX jeton-plateforme], body: hash_including("From" => "ArcSeuil"))).to have_been_made.once
    stub_request(:get, "https://sms.plateforme.example/2010-04-01/Accounts/AC-ACME/Messages/SM1.json").with(basic_auth: %w[AC-ACME jeton-acme])
                                                                                                      .to_return(status: 200, body: { status: "delivered" }.to_json)
    with_tenant(acme) { SmsStatusJob.perform_now(Notification.find_by!(channel: "sms")) } # suivi relu par le même compte
    expect(with_tenant(acme) { Notification.find_by!(channel: "sms").status }).to eq("delivered")
  end

  it "chiffre le compte en base, journalise le changement sans le jeton, et revient au compte de la plateforme" do
    printed = run("seuil:sms:credentials", "acme", env: { "SMS_TENANT_ACCOUNT" => "AC-ACME", "SMS_TENANT_TOKEN" => "jeton-acme", "SMS_TENANT_SENDER" => "+41215550000" })
    expect(printed).not_to include("jeton-acme")
    raw = ActiveRecord::Base.connection.select_value("SELECT sms_gateway_credentials FROM tenants WHERE id = #{acme.id}")
    expect(raw).not_to include("jeton-acme", "AC-ACME")
    expect(acme.reload.sms_gateway_override).to eq(account: "AC-ACME", token: "jeton-acme", sender: "+41215550000")
    run("seuil:sms:clear_credentials", "acme")
    expect(acme.reload.sms_gateway_override).to be_nil
    events = with_tenant(acme) { AuditEvent.where(action: "tenant.sms_credentials_changed").order(:id).to_a }
    expect(events.map { |e| [ e.actor_label, e.after_data ] }).to eq([ [ "console", { "account" => "tenant" } ], [ "console", { "account" => "platform" } ] ])
    expect(events.map { |e| e.attributes.to_json }.join).not_to include("jeton-acme")
    evacuation_sms(acme)
    expect(a_request(:post, %r{/Accounts/AC-AXIONYX/})).to have_been_made.once
  end

  it "refuse un jeu incomplet, une clé inconnue ou une valeur sur deux lignes" do
    [ own.except("token"), own.except("sender"), own.except("account"), own.merge("base_url" => "https://ailleurs.example"),
      own.merge("sender" => "+41\r\nBcc: x") ].each do |bad|
      expect(acme.tap { |t| t.sms_gateway_credentials = bad }).not_to be_valid
    end
    expect(acme.tap { |t| t.sms_gateway_credentials = own }).to be_valid
  end

  # Revue 9c594d1 (LOW) : compte propre de l'entité refusé (jeton révoqué) → l'alerte d'évacuation repart par le compte de
  # la plateforme ; les autres SMS échouent (à corriger), jamais repliés.
  it "renvoie l'alerte d'évacuation par le compte de la plateforme quand le compte de l'entité est refusé, et elle seule" do
    acme.update!(sms_gateway_credentials: own)
    stub_request(:post, "https://sms.plateforme.example/2010-04-01/Accounts/AC-ACME/Messages.json").to_return(status: 401, body: "{}")
    expect(evacuation_sms(acme)).to have_attributes(status: "sent")
    expect(a_request(:post, %r{/Accounts/AC-AXIONYX/Messages\.json})).to have_been_made.once
    expect(with_tenant(acme) { AuditEvent.where(action: "notification.sent").last.after_data }).to include("account" => "platform_fallback")
    reminder = with_tenant(acme) do
      participation = create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: 2.days.from_now))
      Notification.create!(channel: "sms", recipient: "+41791234567", template: "sms.visit_reminder", locale: "fr",
                           visit: participation.visit, status: "queued").tap do |n|
        SmsDeliveryJob.perform_now(n, { visit_visitor: participation })
      end
    end
    expect(reminder.error).to include("authentification refusée") # refus de la passerelle, pas une autre erreur
    expect(reminder.reload.status).to eq("failed")
    expect(a_request(:post, %r{/Accounts/AC-AXIONYX/Messages\.json})).to have_been_made.once # pas de repli pour un autre SMS
  end
end
