# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-04 (identifiant invité PAR VISITE, valable pour sa durée, envoyé par e-mail avec un QR
# WIFI:), NOT-03. Revue du 12/11 (T10) : avec le contrôleur UniFi, chaque arrivée reçoit son propre bon d'accès, que
# l'e-mail présente comme un code (QR « nopass » du réseau ouvert) ; le départ supprime le bon ; le code n'est jamais
# journalisé ni stocké en clair.
RSpec.describe GuestWifi, :midday, :roles do # par bon d'accès UniFi (INT-04)
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { create(:visitor_type, send_wifi: true) } }
  let(:vouchers) { "https://unifi.acme.example/proxy/network/integration/v1/sites/site-1/hotspot/vouchers" }
  let(:unifi) do
    Seuil::Adapters::Wifi::Unifi.new(config: { base_url: "https://unifi.acme.example", api_key: "cle", site_id: "site-1",
                                               ssid: "Acme-Invites", timeout: 5 })
  end

  before do
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(wifi_enabled: true).to_h)
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:wifi, any_args).and_return(unifi)
    codes = %w[1111222233 4444555566]
    stub_request(:post, vouchers).to_return do
      code = codes.shift
      { status: 201, body: { vouchers: [ { id: "v-#{code}", code: code } ] }.to_json }
    end
    stub_request(:delete, %r{#{vouchers}/v-\d+}).to_return(status: 204)
  end

  after { SolidQueue::Job.where(class_name: %w[WifiCredentialJob WifiRevokeJob NotificationDeliveryJob]).delete_all }

  def check_in!(first_name)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: Time.current, duration_min: 90)
      create(:check_in, visit: visit, site: site, visitor: create(:visitor, first_name: first_name, last_name: "Meitner",
                                                                            email: "#{first_name.downcase}@atome.example"))
    end
  end

  it "remet à chaque visiteur son propre bon, pour la durée de sa visite, par e-mail avec un QR du réseau ouvert" do
    lise, otto = check_in!("Lise"), check_in!("Otto")
    first, second = with_tenant(acme) { [ described_class.issue!(lise), described_class.issue!(otto) ] }
    expect([ first.password, second.password ]).to eq(%w[1111222233 4444555566]) # un identifiant par visite
    expect(first).to have_attributes(auth: "voucher", ssid: "Acme-Invites", adapter: "unifi-unverified", delivery: "email")
    expect(first.valid_until).to be_within(1.second).of(lise.visit.ends_at)
    expect(first.qr_payload).to eq("WIFI:T:nopass;S:Acme-Invites;;")
    expect(a_request(:post, vouchers).with(body: hash_including("timeLimitMinutes" => 90, "authorizedGuestLimit" => 1))).to have_been_made.twice
    mail = with_tenant(acme) { VisitorMailer.with(wifi_credential: first).wifi.message }
    body = mail.text_part.decoded + mail.html_part.decoded
    expect(body).to include("Code d'accès\u00A0: 1111222233", "saisissez ce code")
    expect(body).not_to include("Mot de passe")
  end

  it "ne garde jamais le code du bon en clair, ni en base ni au journal" do
    record = with_tenant(acme) { described_class.issue!(check_in!("Lise")) }
    raw = WifiCredential.connection.select_value("SELECT password FROM wifi_credentials WHERE id = #{record.id}")
    expect(raw).not_to include("1111222233")
    expect(CrossTenant::AuditTrail.events_for(acme).map { |e| [ e.after, e.before ] }.flatten.compact.join).not_to include("1111222233")
  end

  it "supprime le bon au départ du visiteur" do
    lise = check_in!("Lise")
    with_tenant(acme) { described_class.issue!(lise) }
    with_tenant(acme) { described_class.revoke!(lise.reload) }
    expect(a_request(:delete, "#{vouchers}/v-1111222233")).to have_been_made.once
    expect(with_tenant(acme) { WifiCredential.find_by!(check_in: lise).revoked_at }).to be_present
  end
end
