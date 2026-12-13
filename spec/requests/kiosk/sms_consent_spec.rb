# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07 (au kiosque, le visiteur sans rendez-vous donne lui-même son accord pour recevoir l'accès
# Wi-Fi par SMS, au numéro qu'il saisit), INT-12 (indicatifs permis de l'entité).
RSpec.describe "Kiosque : accord SMS du visiteur (NOT-07)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) do
    with_tenant(acme) do
      type = VisitorType.install_defaults!.find { |t| !t.group_visit }
      type.update!(send_wifi: true)
      type.form_fields.find_by!(key: "phone").update!(requirement: "optional")
      type
    end
  end

  before do
    # La case n'est proposée que si le site a le Wi-Fi invité actif (remarque R1 du geste A+B+C du 07/12).
    link = hall.site_tenant_for(acme)
    link.update!(settings: link.site_settings.merge(wifi_enabled: true).to_h)
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def arrive(phone:, consent:, last_name: "Curie")
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Marie", last_name: last_name, email: "#{last_name.downcase}@radium.example", phone: phone },
                                       sms_consent: consent }
    expect(response).to have_http_status(:created)
    # Décision d'Axionyx du 02/12 21h33 : la case Wi-Fi ne vaut que pour le SMS Wi-Fi de CETTE visite (sms_wifi_consent),
    # jamais l'accord de la participation (rappel, exercice) ni un accord durable.
    with_tenant(acme) do
      vv = VisitVisitor.order(:id).last.tap { |p| expect(p.visitor.last_name).to eq(last_name) }
      expect([ vv.sms_opt_in, vv.visitor.sms_consent_at ]).to eq([ false, nil ])
      vv.sms_wifi_consent
    end
  end

  it "pose l'accord seulement si le visiteur coche et que son numéro est joignable ; jamais sans case cochée" do
    config = with_tenant(acme) { visitor_type && KioskConfiguration.new(SiteTenant.find_by!(site: hall, tenant: acme)).as_json.to_json }
    expect(config).to include("\"send_wifi\":true", "\"sms_wifi_offered\":true") # type qui envoie le Wi-Fi, site au Wi-Fi actif
    expect(arrive(phone: "079 123 45 67", consent: "true", last_name: "Curie")).to be(true)
    expect(arrive(phone: "079 123 45 68", consent: "false", last_name: "Meitner")).to be(false)
    expect(arrive(phone: "+88212345678", consent: "true", last_name: "Noether")).to be(false)
    with_tenant(acme) do
      expect(AuditEvent.where(action: "visit.sms_consent").map(&:after_data)).to eq([ { "consent" => true, "via" => "kiosk", "scope" => "wifi" } ])
    end
  end
end
