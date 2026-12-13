# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Signature à l'avance par lien (VIS-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let!(:safety) { with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "Casque **obligatoire**" }) } }
  let(:invited) do
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 2.days.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
    end
  end
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }

  def issue = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: "sign") }.last

  def sign(token, signature: png, policies: [ { id: safety.public_id, version: 1 } ])
    post "/visit/#{token}/signatures", params: { signature: signature, policies: policies }
  end

  it "présente le règlement, enregistre la signature « link » une seule fois, puis le kiosque ne la redemande pas" do
    token = issue
    get "/visit/#{token}"
    context = JSON.parse(Nokogiri::HTML5(response.body).at_css("#visit")["data-context"])
    expect(context["policies"].map { |p| p["kind"] }).to eq([ "safety" ])
    expect(context["policies"].sole["html"]).to include("<strong>obligatoire</strong>")
    expect(response.headers["Referrer-Policy"]).to eq("no-referrer")
    sign(token)
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      signature = Signature.sole
      expect([ signature.via, signature.check_in, signature.visitor ]).to eq([ "link", nil, invited.visitor ])
      expect(AuditEvent.where(action: "policy.signed").count).to eq(1)
      expect(PolicySigning.pending(site.site_tenant_for(acme), invited.visitor)).to eq([])
    end
    sign(token)
    expect(response).to have_http_status(:gone) # lien à usage unique
  end

  it "refuse une signature vierge ou une version périmée sans consommer le lien, et un lien expiré" do
    token = issue
    sign(token, signature: "data:image/png;base64,#{Base64.strict_encode64(signature_png(ink: 0))}")
    expect(response.parsed_body["fields"]).to include("signature")
    sign(token, policies: [ { id: safety.public_id, version: 0 } ])
    expect(response.parsed_body["fields"]).to include("policy")
    sign(token)
    expect(response).to have_http_status(:created)
    expired = issue
    travel 15.days do
      get "/visit/#{expired}"
      expect(response).to have_http_status(:gone)
    end
  end

  it "joint le lien de signature à l'invitation, et révoque le précédent au renvoi" do
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: invited).invitation.message }
    url = mail.text_part.decoded[%r{https?://\S+/visit/\S+}]
    expect(url).to be_present
    with_tenant(acme) { VisitorMailer.with(visit_visitor: invited).invitation.message }
    get URI(url).request_uri
    expect(response).to have_http_status(:gone) # révoqué par le renvoi
    with_tenant(acme) { expect(VisitLink.where(purpose: "sign", revoked_at: nil).count).to eq(1) }
  end

  it "n'ajoute pas de lien quand le parcours n'a pas de règlement ou que tout est signé" do
    group = with_tenant(acme) { visitor_type && VisitorType.find_by!(key: "group") }
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: group)
      vv = create(:visit_visitor, visit: visit, visitor: create(:visitor, email: "groupe@x.example"))
      VisitorMailer.with(visit_visitor: vv).invitation.message
      expect(VisitLink.where(purpose: "sign").count).to eq(0) # seul le lien d'annulation (VIS-08) est joint
    end
  end

  describe "relecture b16" do
    it "rend le lien inutilisable quand la visite est annulée ou le visiteur retiré, et révoque les liens à l'annulation" do
      token = issue
      with_tenant(acme) { invited.update!(status: "cancelled") }
      get "/visit/#{token}"
      expect(response).to have_http_status(:gone)
      with_tenant(acme) { invited.update!(status: "expected") && invited.visit.update!(status: "cancelled") }
      sign(token)
      expect(response).to have_http_status(:gone)
      with_tenant(acme) do
        invited.visit.update!(status: "expected")
        VisitRecurrence.cancel!(invited.visit)
        expect(VisitLink.where(revoked_at: nil).count).to eq(0)
      end
    end

    it "ne scelle ni l'adresse IP ni le navigateur du visiteur dans le journal, et pose les en-têtes même en 410" do
      token = issue
      sign(token)
      event = with_tenant(acme) { AuditEvent.find_by!(action: "policy.signed") }
      expect([ event.ip, event.user_agent ]).to eq([ nil, nil ])
      get "/visit/#{token}"
      expect(response).to have_http_status(:gone)
      expect(response.headers.values_at("Referrer-Policy", "Cache-Control")).to eq([ "no-referrer", "no-store" ])
    end

    it "n'enregistre rien pour un règlement déjà signé et un lien d'un autre visiteur n'agit que pour lui", :frozen_clock do
      other = with_tenant(acme) { create(:visit_visitor, visit: invited.visit, visitor: create(:visitor, last_name: "Langevin")) }
      token = issue
      sign(token)
      other_token = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: other.visitor, purpose: "sign") }.last
      post "/visit/#{other_token}/signatures", params: { signature: png, policies: [ { id: safety.public_id, version: 1 } ] }
      with_tenant(acme) { expect(Signature.pluck(:visitor_id)).to contain_exactly(invited.visitor_id, other.visitor_id) }
      again = issue
      get "/visit/#{again}"
      expect(JSON.parse(Nokogiri::HTML5(response.body).at_css("#visit")["data-context"])).to include("policies" => [])
    end

    it "limite les envois à 10 par heure et par jeton", :frozen_clock do
      token = issue
      10.times { sign(token, signature: "x") }
      sign(token, signature: "x")
      expect(response).to have_http_status(:too_many_requests)
    end

    it "exige le jeton CSRF de la page" do
      ActionController::Base.allow_forgery_protection = true
      sign(issue)
      expect(response).to have_http_status(:unprocessable_content).or have_http_status(:forbidden)
    ensure
      ActionController::Base.allow_forgery_protection = false
    end
  end
end
