# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-03, KIO-02 (audit neutre du 26/11, langues : l'e-mail d'accès Wi-Fi partait en français
# après un parcours en anglais). Un visiteur sans rendez-vous enregistré à la borne dans une langue reçoit son accès
# Wi-Fi dans cette langue ; un visiteur pré-annoncé, dans la langue de son invitation.
RSpec.describe "Kiosque : langue de l'e-mail d'accès Wi-Fi", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first.tap { |t| t.update!(send_wifi: true, group_visit: false) } } }

  before do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    map_groups!(acme)
    st = site.site_tenant_for(acme)
    st.update!(settings: st.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Guest", wifi_passphrase: "Phrase-du-Jour-2026",
               wifi_passphrase_updated_at: Time.current)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "envoie l'accès Wi-Fi dans la langue du parcours (anglais)" do
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, locale: "en",
                                       host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Mary", last_name: "Smith", email: "mary@example.org" } }
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      GuestWifi.issue!(CheckIn.sole)
      expect(Notification.where(template: "visitor_mailer.wifi").sole.locale).to eq("en")
    end
  end
end
