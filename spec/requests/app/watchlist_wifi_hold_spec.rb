# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-02, NOT-03 (audit neutre du 26/11, sécurité visible : l'accès Wi-Fi était envoyé à une
# personne signalée « interdite » par la liste de surveillance, alors que son badge était retenu). L'accès Wi-Fi est
# retenu comme le badge jusqu'à la décision de la sécurité ; la réponse au visiteur reste identique (rien ne trahit
# la correspondance) ; une fausse alerte levée libère le badge ET l'accès Wi-Fi.
RSpec.describe "Liste de surveillance : accès Wi-Fi retenu comme le badge (SEC-02)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first.tap { |t| t.update!(send_wifi: true, group_visit: false) } } }

  before do
    map_groups!(acme)
    hall.site_tenant_for(acme).update_settings!(wifi_enabled: true)
    with_tenant(acme) { create(:watchlist_entry, first_name: "Ivan", last_name: "Interdit", company: "Fraude SA", kind: "banned") }
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
allow(GuestWifi).to receive(:after_arrival!).and_wrap_original { |original, check_in| wifi_requested << check_in.id && original.call(check_in) }
  end

  def arrive(first, last, company)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: { first_name: first, last_name: last, company: company } }
    with_tenant(acme) { CheckIn.order(:id).last }
  end

  def wifi_requested = @wifi_requested ||= []


  it "n'envoie pas l'accès Wi-Fi à une personne interdite, l'envoie à une autre, et le libère quand l'alerte est levée" do
    clean = arrive("Marie", "Curie", "Radium SA")
    expect(wifi_requested).to eq([ clean.id ])
    flagged = arrive("Ivan", "Interdit", "Fraude SA")
    expect(wifi_requested).to eq([ clean.id ])

    sign_in("c.rossi")
    alert = with_tenant(acme) { WatchlistAlert.sole }
    post "/app/watchlist_alerts/#{alert.public_id}/clear", as: :json
    expect(response.parsed_body.dig("alert", "state")).to eq("cleared")
    expect(wifi_requested).to eq([ clean.id, flagged.id ])
  end
end
