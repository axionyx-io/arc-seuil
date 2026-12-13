# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07 (le visiteur donne ou retire lui-même son accord SMS par le lien de son invitation),
# INT-12 (indicatifs permis de l'entité), SECU-09 (lien signé, de finalité « sms », à usage limité).
RSpec.describe "Lien visiteur : accord SMS (NOT-07)" do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:visit) { with_tenant(acme) { create(:visit, site: site, scheduled_at: 2.days.from_now) } }
  let(:marie) { with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, email: "marie@radium.example", phone: nil)) } }

  def link_for(vv, purpose: "sms", uses: 10) = with_tenant(acme) { VisitLink.issue!(visit: visit, visitor: vv.visitor, purpose: purpose, uses: uses) }.last

  it "enregistre l'accord au numéro indiqué, puis son retrait ; journal sans le numéro ; la page ne montre que le numéro masqué" do
    token = link_for(marie)
    post "/visit/#{token}/sms", params: { consent: true, phone: "079 123 45 67" }, as: :json
    # La réponse rappelle le numéro enregistré, masqué, jamais en clair.
    expect([ response.status, response.parsed_body ]).to eq([ 201, { "consent" => true, "phone_masked" => "+41 •• ••• •• 67" } ])
    with_tenant(acme) do
      # Numéro gardé sur CETTE participation ; le profil du carnet n'est pas modifié par le lien (revue dc94be0, LOW).
      expect([ marie.reload.sms_opt_in, marie.sms_phone, marie.visitor.reload.phone ]).to eq([ true, "+41791234567", nil ])
      event = AuditEvent.where(action: "visit.sms_consent").sole
      expect(event.after_data).to eq("consent" => true, "via" => "link")
      expect(event.attributes.to_json).not_to include("791234567")
    end
    get "/visit/#{token}"
    expect(response.body).not_to include("791234567")
    expect(response.body).to include("+41 •• ••• •• 67")
    post "/visit/#{token}/sms", params: { consent: false }, as: :json
    expect(response).to have_http_status(:created)
    with_tenant(acme) { expect(marie.reload.sms_opt_in).to be(false) }
  end

  it "refuse un numéro invalide ou d'un pays non permis sans consommer le lien ni rien changer" do
    token = link_for(marie, uses: 1)
    [ "12", "+88212345678" ].each do |phone|
      post "/visit/#{token}/sms", params: { consent: true, phone: phone }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body.dig("fields", "phone")).to be_present
    end
    with_tenant(acme) { expect([ marie.reload.sms_opt_in, marie.sms_phone, marie.visitor.reload.phone ]).to eq([ false, nil, nil ]) }
    post "/visit/#{token}/sms", params: { consent: true, phone: "+41 79 123 45 67" }, as: :json
    expect(response).to have_http_status(:created)
  end

  it "refuse un lien d'une autre finalité, une visite de groupe, et joint le lien à l'invitation et au rappel" do
    post "/visit/#{link_for(marie, purpose: 'sign')}/sms", params: { consent: true, phone: "079 123 45 67" }, as: :json
    expect(response).to have_http_status(:not_found)
    with_tenant(acme) do
      # P5 (V2-9, Axionyx 02/12) : l'invitation parle du rappel de la veille (il y en aura un) ; le rappel lui-même ne propose
      # plus que l'accès Wi-Fi par SMS (le rappel est déjà là).
      { invitation: "visitor_mailer.invitation.sms", reminder: "visitor_mailer.invitation.sms_wifi_only" }.each do |kind, key|
        text = VisitorMailer.with(visit_visitor: marie).public_send(kind).message.text_part.decoded
        expect(text).to include(I18n.t(key, locale: :fr))
      end
      expect(VisitLink.where(purpose: "sms", revoked_at: nil).count).to eq(1) # un renvoi révoque le précédent
      visit.visitor_type.update!(group_visit: true)
    end
    post "/visit/#{link_for(marie)}/sms", params: { consent: true, phone: "079 123 45 67" }, as: :json
    expect(response).to have_http_status(:not_found)
    with_tenant(acme) do
      text = VisitorMailer.with(visit_visitor: marie).invitation.message.text_part.decoded
      expect(text).not_to include(I18n.t("visitor_mailer.invitation.sms", locale: :fr))
    end
  end

  it "ne modifie jamais le numéro du carnet : le rappel part au numéro donné pour cette visite, l'autre visite garde le profil" do
    with_tenant(acme) { marie.visitor.update!(phone: "+41 79 000 00 01") }
    post "/visit/#{link_for(marie)}/sms", params: { consent: true, phone: "079 123 45 67" }, as: :json
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      expect([ marie.visitor.reload.phone, marie.reload.sms_number ]).to eq([ "+41 79 000 00 01", "+41791234567" ])
      other = create(:visit_visitor, visit: create(:visit, site: site), visitor: marie.visitor)
      expect(other.sms_number).to eq("+41 79 000 00 01")
    end
  end
end
