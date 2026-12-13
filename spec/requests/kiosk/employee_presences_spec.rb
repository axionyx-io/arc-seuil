# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-02 (contredite par la V2), V2-1 (Axionyx 02/12, vocal 42 : « enlever la notion de je suis
# employé pointé ») ; décisions Q1 et E1 d'Axionyx : le pointage des employés est RETIRÉ du kiosque. Les trois routes
# /kiosk/employee_presences* n'existent plus (404 même avec un QR personnel valable et le réglage activé), rien n'est
# écrit, et l'état de la tablette ne porte plus aucun réglage de pointage. Le code et les données de présence restent
# (« Ma présence » du back-office, derrière le paramètre d'entité : spec/requests/app/employee_presence_spec.rb).
RSpec.describe "Kiosque : pointage des employés retiré (V2-1)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:employee) do
    with_tenant(acme) do
      create(:user, name: "Anne Martin").tap do |user|
        create(:role_assignment, tenant: acme, user: user, role: Role.built_in.find_by!(key: "host"), source: "manual")
      end
    end
  end

  before do
    Seuil::Permissions.install_built_in_roles!
    # Ancien réglage activé en base (entité ET site) : il ne rouvre rien au kiosque.
    acme.update!(employee_presence_enabled: true)
    site.site_tenant_for(acme).update_settings!("employee_presence" => true)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  %w[employee_presences employee_presences/lookup employee_presences/leave].each do |path|
    it "POST /kiosk/#{path} répond 404 avec un QR personnel valable, et n'écrit aucune présence" do
      token = with_tenant(acme) { EmployeeQrCode.issue!(employee).token }
      post "/kiosk/#{path}", params: { tenant: acme.public_id, token: token }
      expect(response).to have_http_status(:not_found)
      expect(with_tenant(acme) { EmployeePresence.count }).to eq(0)
    end
  end

  it "l'état de la tablette ne porte plus le réglage de pointage" do
    get "/kiosk/state", as: :json
    tenant = response.parsed_body["tenants"].sole
    expect(tenant).not_to have_key("employee_presence")
    expect(response.body).not_to include("employee")
  end
end
