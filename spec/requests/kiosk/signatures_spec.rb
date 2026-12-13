# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : règlement signé au doigt (KIO-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } } # visiteur : parcours avec « policy »
  let!(:internal) { with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, validity_days: 365) } }
  let!(:safety) { with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, validity_days: 30, body_i18n: { "fr" => "# Casque\n**obligatoire**" }) } }
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }
  let(:identity) { { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def pending(answers = identity) = post("/kiosk/policies", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, identity: answers, answers: answers }).then { response.parsed_body["policies"] }

  def shown(policies) = policies.map { |p| { id: p["id"], version: p["version"] } }

  def arrive(signature: png, policies: nil)
    # Visite suivante du même visiteur : la précédente est finie (un seul passage ouvert par fiche, 28/11 20h35).
    with_tenant(acme) { CheckIn.present.find_each { |check_in| ArrivalRecorder.depart!(check_in, origin: "desk") } }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: identity, signature: signature, policies: policies || shown(pending) }
  end

  it "présente les règlements actifs, enregistre une signature chiffrée par règlement avec version et échéance" do
    policies = pending
    expect(policies.map { |p| p["kind"] }).to eq(%w[internal safety])
    expect(policies.last["html"]).to include(%(<h2 class="rt-h1">Casque</h2>), "<strong>obligatoire</strong>")
    arrive
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      signatures = Signature.order(:id).to_a
      expect(signatures.map { |s| [ s.policy.kind, s.policy_version, s.via ] }).to eq([ [ "internal", 1, "kiosk" ], [ "safety", 1, "kiosk" ] ])
      expect(signatures.last.expires_at).to be_within(1.second).of(signatures.last.signed_at + 30.days)
      raw = File.binread(ActiveStorage::Blob.service.path_for(signatures.first.image.blob.key))
      expect(raw).not_to start_with("\x89PNG".b) # chiffré au repos
      expect(signatures.first.image.download).to start_with("\x89PNG".b)
      expect(AuditEvent.where(action: "policy.signed").count).to eq(2)
    end
  end

  # La dispense se décide à l'arrivée, par le serveur ; la liste servie au visiteur sans rendez-vous ne dépend jamais
  # Geste réel du 02/12 (V2 point 15, mineur) : un visiteur germanophone sans texte allemand est prévenu que le texte
  # présenté est le français ; le titre reste celui de sa langue (empreinte signée au kiosque inchangée).
  it "dit au visiteur que le texte retombe sur la langue de référence" do
    with_tenant(acme) { safety.update_columns(title_i18n: { "fr" => "Sécurité", "de" => "Sicherheit" }) } # rubocop:disable Rails/SkipsModelValidations -- titre DE seul
    policies = post("/kiosk/policies", params: { tenant: acme.public_id, answers: identity, locale: "de" }).then { response.parsed_body["policies"] }
    expect(policies.last).to include("title" => "Sicherheit", "locale" => "fr", "fallback" => true)
    expect(policies.last["html"]).to include("Casque")
    fr = post("/kiosk/policies", params: { tenant: acme.public_id, answers: identity, locale: "fr" }).then { response.parsed_body["policies"] }
    expect(fr.last).to include("locale" => "fr", "fallback" => false)
  end

  # de l'identité saisie (G5 du 13/11, LOW 1 : pas d'oracle « a déjà signé, donc est déjà venu »).
  it "ne redemande pas la signature tant qu'elle est valable, la redemande pour une nouvelle version" do
    arrive
    # V2-14 : l'écran suit la même dispense que l'arrivée (correspondance forte) : rien pour ce visiteur, tout pour un inconnu.
    expect(pending.size).to eq(0)
    expect(pending({ first_name: "Ina", last_name: "Connue" }).size).to eq(2)
    arrive(signature: nil, policies: [])
    expect(response).to have_http_status(:created)
    with_tenant(acme) { expect(Signature.count).to eq(2) }

    with_tenant(acme) { safety.revise!(body_i18n: { "fr" => "Casque et gilet" }) }
    arrive(signature: nil, policies: [])
    expect(response.parsed_body["fields"]).to include("signature")
    travel 31.days do
      arrive(signature: nil, policies: [])
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it "exige la signature, une image PNG valable et la version courante affichée" do
    arrive(signature: nil)
    expect(response.parsed_body["fields"]).to eq("signature" => "Merci de signer dans le cadre.")
    arrive(signature: "data:image/png;base64,#{Base64.strict_encode64('<svg onload=alert(1)>')}")
    expect(response.parsed_body["fields"]).to include("signature")
    arrive(signature: "data:image/png;base64,#{'A' * 500_000}")
    expect(response.parsed_body["fields"]).to include("signature")
    arrive(policies: [ { id: internal.public_id, version: 1 }, { id: safety.public_id, version: 0 } ])
    expect(response.parsed_body["fields"]).to include("policy")
    with_tenant(acme) { expect([ Signature.count, CheckIn.count ]).to eq([ 0, 0 ]) }
  end

  it "fait signer un pré-annoncé par son jeton, une seule fois" do
    invited = with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Pierre", last_name: "Curie"))
    end
    token = with_tenant(acme) { QrToken.arrival(invited, origin: "invitation") }
    post "/kiosk/policies", params: { tenant: acme.public_id, token: token }
    policies = response.parsed_body["policies"]
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
    expect(response.parsed_body["fields"]).to include("signature")
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token, signature: png, policies: shown(policies) }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { expect(invited.visitor.signatures.count).to eq(2) }
  end

  it "ne demande rien pour un type sans écran de règlement" do
    visitor_type
    group = with_tenant(acme) { VisitorType.find_by!(key: "group") }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: group.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: identity, participants_count: 3 }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { expect(Signature.count).to eq(0) }
  end

  describe "relecture b09" do
    it "redemande la signature à un homonyme de la même entreprise (pas de dispense sans e-mail identique)" do
      namesake = with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: nil) }
      with_tenant(acme) { [ internal, safety ].each { |p| create(:signature, visitor: namesake, policy: p, expires_at: 30.days.from_now) } }
      expect(pending({ first_name: "Marie", last_name: "Curie", company: "Radium SA" }).size).to eq(2)
      post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                         answers: { first_name: "Marie", last_name: "Curie", company: "Radium SA" } }
      expect(response.parsed_body["fields"]).to include("signature")
    end

    it "fige les empreintes du texte affiché et de l'image ré-encodée, et refuse un PNG vierge" do
      post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                         answers: identity, signature: "data:image/png;base64,#{Base64.strict_encode64(signature_png(ink: 0))}",
                                         policies: shown(pending) }
      expect(response.parsed_body["fields"]).to include("signature")
      post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                         answers: identity, locale: "de", policies: shown(pending),
                                         signature: "data:image/png;base64,#{Base64.strict_encode64(signature_png + 'IEND-parasite'.b)}" }
      expect(response).to have_http_status(:created)
      with_tenant(acme) do
        signature = Signature.find_by!(policy: safety)
        expect([ signature.locale, signature.policy_sha256 ]).to eq([ "de", safety.content_sha256("de") ])
        expect(signature.image.download).not_to include("parasite")
        expect(signature).to be_intact
      end
    end

    it "refuse les identifiants de règlements d'une autre entité ou d'une version forgée" do
      globex_policy = with_tenant(create(:tenant, :globex)) { create(:policy, kind: "internal", version: 1, active: true) }
      arrive(policies: [ { id: globex_policy.public_id, version: 1 }, { id: safety.public_id, version: 1 } ])
      expect(response.parsed_body["fields"]).to include("policy")
      arrive(policies: [ { id: internal.public_id, version: 2 }, { id: safety.public_id, version: 1 } ])
      expect(response.parsed_body["fields"]).to include("policy")
    end

    it "limite /kiosk/policies à 30 par minute, répond 401 à un kiosque révoqué", :frozen_clock do
      30.times { pending }
      post "/kiosk/policies", params: { tenant: acme.public_id, answers: identity }
      expect(response).to have_http_status(:too_many_requests)
      Rack::Attack.cache.store.clear
      kiosk.revoke!
      post "/kiosk/policies", params: { tenant: acme.public_id, answers: identity }, headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
