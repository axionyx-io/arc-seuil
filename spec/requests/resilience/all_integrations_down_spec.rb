# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, REC-05, REC-07, NOT-01, NOT-03, INT-02, INT-03, INT-04, URG-01, DISP-02
# Résilience (leçon de la panne Microsoft 365 des 12-13/11/2026) : contrôle d'accès (Exos), Wi-Fi (UniFi), imprimante
# du serveur ET Microsoft 365 (Graph, délai dépassé par WebMock) tombent ensemble. L'arrivée au kiosque est enregistrée
# tout de suite, chaque job et chacune de ses relances s'exécutent sans exception non rattrapée, chaque échec est tracé
# pour la réception, l'hôte est prévenu par le relais SMTP de secours, et le visiteur figure sur la liste d'urgence.
RSpec.describe "Résilience : toutes les intégrations en panne en même temps", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:delivery) do
    with_tenant(acme) do
      VisitorType.install_defaults!.find { |t| t.key == "delivery" }.tap do |type|
        type.update!(access_profile: "visiteur", send_wifi: true, print_label: true, group_visit: false)
      end
    end
  end
  let(:answers) { { first_name: "Marie", last_name: "Curie", company: "Radium SA" } }
  let(:exos) { raising("ResilienceDownExos", Seuil::Adapters::AccessControl::Fake, :create_person, :issue_badge, :revoke_badge, :status, "Exos HTTP 503") }
  let(:unifi) { raising("ResilienceDownUnifi", Seuil::Adapters::Wifi::Fake, :create_guest, :revoke_guest, "UniFi injoignable") }
  let(:printer) { raising("ResilienceDownPrinter", Seuil::Adapters::Printing::Fake, :print_label, "imprimante injoignable") }
  let(:graph) do
    Seuil::Adapters::Messaging::Microsoft365.new(config: { tenant_id: "acme-tenant", client_id: "app", client_secret: "secret",
                                                           mailbox: "accueil@acme.example", timeout: 1 })
  end

  # Adaptateur « réel » en panne (classe nommée : jamais prise pour une simulation, Describable#simulated?).
  def raising(name, base, *methods, message)
    stub_const(name, Class.new(base) do
      methods.each { |method| define_method(method) { |*, **| raise base.superclass::Unavailable, message } }
    end).new
  end


  # Exécute les jobs en file, relances comprises (retry_on remet en file avec un délai : on n'attend pas), comme le
  # ferait Solid Queue sur la durée de la panne. Une exception non rattrapée ferait échouer l'exemple.
  def drain_jobs!(rounds: 12)
    rounds.times do
      jobs = SolidQueue::Job.where(finished_at: nil).order(:id).to_a
      break if jobs.empty?

      jobs.each do |job|
        job.destroy!
        ActiveJob::Base.execute(job.arguments)
      end
    end
  end

  before do
    map_groups!(acme)
    site.site_tenant_for(acme).update_settings!(access_control: true, wifi_enabled: true)
    acme.update!(settings: (acme.settings || {}).merge("adapters" => { "printing" => "fake" }))
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging).and_return("microsoft365")
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging_fallback).and_return("smtp")
    allow(Seuil::Adapters).to receive(:for).and_wrap_original do |original, domain, **options|
      case domain.to_sym
      when :access_control then exos
      when :wifi then unifi
      when :printing then printer
      when :messaging then options[:name].to_s == "smtp" ? original.call(domain, **options) : graph
      else original.call(domain, **options)
      end
    end
    stub_request(:post, %r{login\.microsoftonline\.com}).to_timeout
    stub_request(:post, %r{graph\.microsoft\.com}).to_timeout
    ActionMailer::Base.deliveries.clear
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  after { SolidQueue::Job.delete_all }

  def arrive!
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: answers }
    expect(response).to have_http_status(:created)
    expect { drain_jobs! }.not_to raise_error
  end

  it "enregistre l'arrivée et trace chaque panne pour la réception, sans jamais un faux « badge émis »" do
    arrive!
    with_tenant(acme) do
      badge = Badge.find_by!(check_in: CheckIn.sole)
      expect(badge.sync_state).not_to eq("issued")
      expect(badge.failing_since).to be_present # la reprise et l'alerte réception suivent (BadgeLifecycle)
      expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("check_in.arrived", "badge.failed", "wifi.failed", "label.failed")
    end
  end

  it "prévient l'hôte par le relais SMTP de secours et garde le visiteur sur la liste d'urgence (JSON et PDF)" do
    arrive!
    with_tenant(acme) { expect(Notification.where(template: "host_mailer.visitor_arrived").pluck(:status)).to eq([ "sent" ]) }
    expect(ActionMailer::Base.deliveries.flat_map(&:to)).to include("d.favre@acme.example")
    expect(a_request(:post, %r{login\.microsoftonline\.com})).to have_been_made.at_least_once
    sign_in("a.martin")
    get "/app/emergency", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "Marie Curie" ])
    get "/app/emergency.pdf", params: { site: site.public_id }
    expect([ response.status, response.media_type ]).to eq([ 200, "application/pdf" ])
  end

  it "un adaptateur Wi-Fi mal configuré ne change jamais la réponse d'une arrivée enregistrée en erreur 500" do
    allow(Seuil::Adapters).to receive(:for).with(:wifi, any_args).and_raise(ArgumentError, "UniFi : api_key manquant")
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: answers }
    expect(response).to have_http_status(:created)
    expect(response.parsed_body["wifi"]).to be_nil
    with_tenant(acme) { expect(CheckIn.count).to eq(1) }
  end

  it "le départ passe lui aussi ; Exos revenu, aucune relance n'active le badge d'un visiteur parti" do
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: answers }
    drain_jobs!
    sign_in("a.martin")
    check_in = with_tenant(acme) { CheckIn.sole }
    post "/app/check_ins/#{check_in.public_id}/departure", as: :json
    expect(response).to have_http_status(:ok)
    allow(exos).to receive(:create_person).and_call_original # Exos revient
    allow(exos).to receive(:issue_badge).and_call_original
    # La relance d'émission programmée pendant la panne s'exécute après le départ, Exos revenu (en spec, elle ne part
    # pas seule : after_all_transactions_commit attend la transaction des fixtures).
    with_tenant(acme) { expect { BadgeSyncJob.perform_now(Badge.find_by!(check_in: check_in)) }.not_to raise_error }
    with_tenant(acme) do
      expect(check_in.reload.left_at).to be_present
      badge = Badge.find_by!(check_in: check_in)
      expect([ badge.sync_state, badge.external_ref ]).to eq([ "deactivated", nil ]) # jamais émis, simplement clos
    end
    expect(exos).not_to have_received(:issue_badge)
  end
end
