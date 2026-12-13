# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-07, NOT-07, NOT-03 (refonte visuelle 27/11, points 9 et 18 ; précision d'Axionyx du 27/11 21h07 :
# « Tu changes pas le fait SMS, mais tu mets un phrase démo avec mail seulement »). Sur l'instance de démonstration
# (production + SEUIL_DEMO_MODE=1) avec le SMS remis par e-mail : l'écran d'urgence le dit (drapeau sms_demo_email) et
# reçoit le texte du SMS d'évacuation pour l'aperçu ; la borne annonce un accès Wi-Fi « par SMS » avec la phrase de
# démonstration. Jamais hors démonstration, et rien ne change avec le factice.
RSpec.describe "Écrans : SMS de démonstration remis par e-mail", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }

  def production!(demo:)
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Seuil::Demo).to receive_messages(enabled?: demo, verified?: demo)
  end

  def sms_adapter(name)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return(name)
  end

  before { map_groups!(acme) }

  it "urgence en démonstration : SMS proposé, drapeau « remis par e-mail » et texte du SMS d'évacuation pour l'aperçu" do
    production!(demo: true)
    sms_adapter("demo_email")
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body).to include("sms_available" => true, "sms_simulated" => false, "sms_demo_email" => true)
    expect(response.parsed_body["sms_demo_preview"]).to eq(I18n.t("sms.evacuation", site: "Hall commun", locale: :fr))
  end

  it "factice ou hors démonstration : ni drapeau ni texte" do
    production!(demo: true)
    sms_adapter("fake")
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body).to include("sms_simulated" => true, "sms_demo_email" => false)
    expect(response.parsed_body).not_to have_key("sms_demo_preview")
  end

  it "borne : accès Wi-Fi annoncé « sms_demo_email » en démonstration, jamais « simulé »" do
    production!(demo: true)
    sms_adapter("demo_email")
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    site_tenant = hall.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Guest",
                        wifi_passphrase: "phrase-du-jour-26", wifi_passphrase_updated_at: Time.current)
    check_in = with_tenant(acme) do
      visit = create(:visit, site: hall, visitor_type: create(:visitor_type, send_wifi: true), scheduled_at: Time.current)
      create(:check_in, visit: visit, site: hall, visitor: create(:visitor, email: "lise@atome.example")).tap do |c|
        VisitVisitor.create!(visit: visit, visitor: c.visitor, sms_opt_in: true, sms_phone: "+41791234567")
      end
    end
    expect(with_tenant(acme) { GuestWifi.announcement(check_in) }).to eq("sms_demo_email")
  end
end
