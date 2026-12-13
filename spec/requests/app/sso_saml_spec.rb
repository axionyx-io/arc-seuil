# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09 (connexion unique SAML 2.0 par entité), SECU-03, SECU-04, ADM-09
# Contre un fournisseur SAML simulé (FakeSaml::Idp) : assertion signée exigée, signature d'une autre clé, contenu modifié
# après signature, deux assertions (emballage de signature), autre audience (entité d'à côté), horloge, réponse non
# sollicitée, réponse rejouée, groupe d'une autre entité.
RSpec.describe "Connexion unique SAML /app/sso", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:idp) { FakeSaml::Idp.new(name: "acme") }
  let!(:provider) { configure_saml!(acme, idp) }

  before do
    Seuil::Permissions.install_built_in_roles!
    with_tenant(acme) { create(:group_role_mapping, group_dn: "saml:grp-reception", role: Role.built_in.find_by!(key: "reception")) }
    with_tenant(globex) { create(:group_role_mapping, group_dn: "saml:grp-reception", role: Role.built_in.find_by!(key: "admin")) }
  end

  # Départ, puis la réponse du fournisseur postée à l'ACS, relayée par la page d'Arc Seuil à saml_finish.
  def saml_login(**options)
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    expect(provider_url).to be_present
    request_data = idp.read_request(provider_url)
    saml = idp.response_for(request_data, **{ groups: [ "grp-reception" ] }.merge(options))
    post "/app/sso/saml/acs", params: { SAMLResponse: saml, RelayState: request_data[:relay_state] }
    expect(response).to have_http_status(:ok)
    token = relay_token
    finish(saml, request_data[:relay_state], token)
    { saml: saml, request: request_data, token: token }
  end

  def relay_token = Nokogiri::HTML(response.body).at_css("input[name=relay_token]")&.[]("value")

  def finish(saml, relay_state, token, headers: { "Origin" => "http://www.example.com" })
    post "/app/sso/saml/finish", params: { SAMLResponse: saml, RelayState: relay_state, relay_token: token }, headers: headers
  end

  def reasons = AuditEvent.unscoped.where(action: "session.login_failed").order(:id).map { |e| e.after_data["reason"] }

  def user = User.find_by(login: "bea.keller@acme.example")

  it "envoie une demande signée vers le fournisseur, accepte l'assertion signée et ne donne que les rôles de l'entité" do
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    request_data = idp.read_request(provider_url)
    expect([ provider_url.start_with?(idp.sso_url), request_data[:relay_state].length >= 43 ]).to eq([ true, true ])
    expect(request_data).to include(acs: "http://www.example.com/app/sso/saml/acs", issuer: "http://www.example.com/app/sso/saml/#{provider.public_id}")

    saml = idp.response_for(request_data, groups: [ "GRP-Reception" ])
    post "/app/sso/saml/acs", params: { SAMLResponse: saml, RelayState: request_data[:relay_state] }
    expect(response.body).to include('id="sso-continue"', "/app-sso-continue.js")
    expect(response.headers["Set-Cookie"].to_s).not_to include("seuil_session", "_seuil") # le relais n'ouvre ni ne réécrit rien
    finish(saml, request_data[:relay_state], relay_token)
    expect(response).to redirect_to("/app")
    expect([ user.source, CrossTenant::Authentication.roles_for(user, acme).map(&:key), CrossTenant::Authentication.tenants_for(user).to_a ])
      .to eq([ "sso", [ "reception" ], [ acme ] ])
    expect(AuditEvent.unscoped.where(action: "session.login").last.after_data).to eq("source" => "saml")
    expect(with_tenant(acme) { RoleAssignment.find_by(user: user).source }).to eq("sso_group")
  end

  it "refuse une assertion sans signature, signée par une autre clé, ou modifiée après signature" do
    saml_login(signed: false)
    saml_login(sign_with: OpenSSL::PKey::RSA.generate(2048))
    saml_login(tamper: ->(xml) { xml.sub("bea.keller@acme.example", "ceo@acme.example") })
    expect(response).to have_http_status(:unprocessable_content)
    expect(reasons).to eq(%w[sso_assertion_invalid] * 3)
    expect(User.where(source: "sso")).to be_empty
  end

  it "refuse une assertion valablement signée mais en SHA-1 (algorithme minimal : RSA-SHA-256)" do
    saml_login(sha1: true)
    expect([ response.status, reasons ]).to eq([ 422, %w[sso_assertion_invalid] ])
  end

  it "refuse l'emballage de signature (une assertion signée et une assertion ajoutée)" do
    saml_login(duplicate_assertion: true)
    expect(response).to have_http_status(:unprocessable_content)
    expect([ reasons, User.find_by(login: "intrus@acme.example") ]).to eq([ %w[sso_assertion_invalid], nil ])
  end

  it "refuse une assertion destinée à une autre entité (audience), expirée, ou qui ne répond pas à notre demande" do
    other = with_tenant(globex) { create(:sso_provider, protocol: "saml", saml_idp_entity_id: idp.entity_id, saml_idp_sso_url: idp.sso_url, saml_idp_certificate: idp.pem) }
    saml_login(audience: "http://www.example.com/app/sso/saml/#{other.public_id}")
    saml_login(not_on_or_after: 2.minutes.ago)
    saml_login(in_response_to: nil) # réponse non sollicitée
    saml_login(in_response_to: "_demande-d-un-autre-navigateur")
    expect(reasons).to eq(%w[sso_assertion_invalid] * 4)
  end

  it "refuse une réponse rejouée (demande à usage unique) et un RelayState d'une autre demande" do
    first = saml_login
    expect(response).to redirect_to("/app")
    delete "/app/session"
    finish(first[:saml], first[:request][:relay_state], first[:token])
    expect(response).to have_http_status(:unprocessable_content)

    post "/app/sso", params: { email: "bea.keller@acme.example" }
    request_data = idp.read_request(provider_url)
    saml = idp.response_for(request_data, groups: [ "grp-reception" ])
    post "/app/sso/saml/acs", params: { SAMLResponse: saml, RelayState: "autre-state" }
    finish(saml, "autre-state", relay_token)
    expect(response).to have_http_status(:unprocessable_content)
    expect(reasons).to eq(%w[sso_expired sso_state])
  end

  it "groupe relié seulement dans une autre entité : aucun rôle ; login hors domaine prouvé : refus" do
    saml_login(groups: [ "grp-inconnu" ])
    saml_login(login: "ceo@globex.example")
    expect(reasons).to eq(%w[sso_no_role sso_domain_mismatch])
    with_tenant(globex) { expect(RoleAssignment.where(user: user)).to be_empty }
  end

  it "dépassement de groupes Entra (lien au lieu de la liste) : refus explicite" do
    saml_login(attributes: { Authentication::SamlLogin::GROUPS_OVERAGE => [ "https://graph.microsoft.com/v1.0/users/x/getMemberObjects" ] })
    expect(response.body).to include("trop de groupes")
  end

  it "refuse un certificat de fournisseur faible ou expiré au réglage" do
    weak = OpenSSL::PKey::RSA.generate(1024)
    expired_key = OpenSSL::PKey::RSA.generate(2048)
    with_tenant(acme) do
      expect(provider.update(saml_idp_certificate: FakeSaml::Idp.certificate_for(weak, "CN=faible").to_pem)).to be(false)
      expect(provider.update(saml_idp_certificate: FakeSaml::Idp.certificate_for(expired_key, "CN=vieux", not_after: 1.day.ago).to_pem)).to be(false)
      expect(provider.update(saml_idp_certificate: "pas un certificat", saml_idp_sso_url: "http://login.acme-idp.example/saml2")).to be(false)
      expect(provider.errors.attribute_names).to contain_exactly(:saml_idp_certificate, :saml_idp_sso_url)
    end
  end

  it "saml_finish exige le jeton de relais de CETTE réponse et l'origine de l'application (falsification refusée)" do
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    request_data = idp.read_request(provider_url)
    saml = idp.response_for(request_data, groups: [ "grp-reception" ])
    other = idp.response_for(request_data, groups: [ "grp-reception" ])
    post "/app/sso/saml/acs", params: { SAMLResponse: other, RelayState: request_data[:relay_state] }
    token_for_other = relay_token
    finish(saml, request_data[:relay_state], nil)
    finish(saml, request_data[:relay_state], token_for_other)
    post "/app/sso/saml/acs", params: { SAMLResponse: saml, RelayState: request_data[:relay_state] }
    token = relay_token
    finish(saml, request_data[:relay_state], token, headers: { "Origin" => "https://evil.example" })
    finish(saml, request_data[:relay_state], token, headers: {})
    expect(response).to have_http_status(:unprocessable_content)
    travel(3.minutes) { finish(saml, request_data[:relay_state], token) }
    expect([ response.status, User.where(source: "sso").count ]).to eq([ 422, 0 ])
    finish(saml, request_data[:relay_state], token)
    expect(response).to redirect_to("/app") # jeton juste, origine juste, demande encore en session
  end

  it "refuse un NameID « transient » (identifiant changeant à chaque connexion)" do
    saml_login(name_id_format: "urn:oasis:names:tc:SAML:2.0:nameid-format:transient")
    expect(reasons).to eq(%w[sso_subject])
  end

  it "le relais (ACS) ne vérifie ni n'ouvre rien, et refuse une réponse vide ou démesurée" do
    post "/app/sso/saml/acs", params: { SAMLResponse: "" }
    expect(response).to have_http_status(:unprocessable_content)
    post "/app/sso/saml/acs", params: { SAMLResponse: "A" * (Authentication::SamlLogin::MAX_RESPONSE_BYTES + 1) }
    expect(response).to have_http_status(:unprocessable_content)
    expect(AuditEvent.unscoped.where(action: %w[session.login session.login_failed])).to be_empty
  end
end
