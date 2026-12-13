# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11, SECU-03 — (trouvé par l'écrivain G, ordre d'Axionyx du 28/11, lot C) :
# Kiosk#revoke! n'effaçait pas un code d'activation déjà émis ; un code généré AVANT la révocation pouvait réactiver la
# tablette pendant ses 15 minutes. La révocation invalide tout code en cours (journalisé : kiosk.revoked dit
# activation_code_cleared) ; un nouveau code remplace le précédent (une seule empreinte par borne). Non-régression : un
# code émis APRÈS la révocation réactive la tablette (réactivation volontaire).
RSpec.describe "Borne : code d'activation et révocation (ADM-11)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:kiosk) { create(:kiosk, site: create(:site, name: "Acme — siège", tenants: [ acme ])) }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def issue_code
    post "/app/kiosks/#{kiosk.public_id}/activation_code"
    response.parsed_body.fetch("code")
  end

  def activate(code) = post("/kiosk/activate", params: { code: code })

  it "refuse un code émis avant la révocation (message de la borne pour un code refusé) et le journalise" do
    code = issue_code
    post "/app/kiosks/#{kiosk.public_id}/revoke"
    expect(response).to have_http_status(:ok)
    activate(code)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("kiosk.activation.invalid", locale: :fr))
    expect(kiosk.reload).not_to be_active
    expect(kiosk).to have_attributes(activation_code_digest: nil, activation_expires_at: nil)
    event = with_tenant(acme) { AuditEvent.where(action: "kiosk.revoked").last }
    expect(event.after_data).to include("activation_code_cleared" => true)
  end

  it "un nouveau code invalide le précédent" do
    first = issue_code
    second = issue_code
    activate(first)
    expect(response).to have_http_status(:unprocessable_content)
    activate(second)
    expect(kiosk.reload).to be_active
  end

  it "non-régression : un code émis APRÈS la révocation réactive la tablette" do
    activate(issue_code)
    expect(kiosk.reload).to be_active
    post "/app/kiosks/#{kiosk.public_id}/revoke"
    expect(kiosk.reload).not_to be_active
    activate(issue_code)
    expect(response).to redirect_to("/kiosk")
    expect(kiosk.reload).to be_active
  end
end
