# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09 (connexion unique OIDC et SAML dans le navigateur), SECU-03, ADM-09
# Le navigateur va vraiment chez le fournisseur simulé : sa page d'autorisation est servie par Playwright (interception de
# l'adresse du fournisseur), le retour arrive au serveur de test, l'échange du code et les clés passent par WebMock.
RSpec.describe "Connexion unique OIDC dans le navigateur", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:idp) { FakeOidc::Idp.new(name: "acme").stub! }

  before do
    resolve_idp_publicly!
    map_groups!(acme)
    configure_oidc!(acme, idp)
    with_tenant(acme) { create(:group_role_mapping, group_dn: "oidc:grp-reception", role: Role.built_in.find_by!(key: "reception")) }
  end

  # Page d'autorisation du fournisseur : un bouton « Accepter » qui renvoie au retour d'Arc Seuil avec le code émis.
  def serve_idp_authorize!(claims)
    page.driver.with_playwright_page do |playwright|
      playwright.route("#{idp.authorization_endpoint}*", lambda do |route, request|
        grant = idp.authorize(request.url, claims)
        back = "#{grant[:redirect_uri]}?#{URI.encode_www_form(code: grant[:code], state: grant[:state])}"
        route.fulfill(status: 200, contentType: "text/html",
                      body: %(<!doctype html><html lang="fr"><title>Fournisseur</title><main><a href="#{ERB::Util.h(back)}">Accepter</a></main></html>))
      end)
    end
  end

  it "se connecte par le fournisseur, arrive sur le tableau de l'entité, le compte de secours restant proposé" do
    serve_idp_authorize!("groups" => [ "grp-reception" ], "name" => "Bea Keller")
    visit "/app"
    expect(page).to have_field("Identifiant")
    expect(page).to have_field("Mot de passe")
    within("[data-testid='sso']") { expect(page).to have_field("Adresse professionnelle") }
    expect_accessible("connexion avec connexion unique")

    fill_in "Adresse professionnelle", with: "bea.keller@acme.example"
    click_button "Continuer avec la connexion unique"
    click_link "Accepter"
    expect(page).to have_css("[data-testid='signed-in']", text: "Bea Keller")
    expect(page).to have_content("Acme SA")
    expect(User.find_by!(login: "bea.keller@acme.example").source).to eq("sso")
  end

  it "fournisseur en panne : la page le dit et le formulaire du compte de secours reste là" do
    WebMock.stub_request(:post, idp.token_endpoint).to_timeout
    serve_idp_authorize!("groups" => [ "grp-reception" ])
    visit "/app/session/new"
    fill_in "Adresse professionnelle", with: "bea.keller@acme.example"
    click_button "Continuer avec la connexion unique"
    click_link "Accepter"
    expect(page).to have_css("[data-testid='sso-unavailable']", text: "Le fournisseur de connexion ne répond pas")
    expect(page).to have_field("Identifiant")
    expect(page).to have_field("Mot de passe")
    expect_accessible("connexion, fournisseur en panne")
  end

  it "l'administrateur règle le fournisseur et ses domaines dans l'écran des rôles" do
    with_tenant(acme) { SsoProvider.destroy_all }
    sign_in_through_ui("b.keller")
    click_link "Rôles"
    within("[data-testid='sso-settings']") do
      expect(page).to have_css("[data-testid='sso-redirect-uri']", text: "/app/sso/callback")
      check "Activer la connexion unique"
      fill_in "Émetteur (issuer)", with: idp.issuer
      fill_in "Identifiant de l'application (client)", with: idp.client_id
      fill_in "Secret de l'application", with: "secret-de-test"
      click_button "Enregistrer"
      expect(page).to have_content("Réglage enregistré.")
      fill_in "Domaine", with: "globex-demo.example"
      click_button "Ajouter"
      expect(page).to have_css("[data-domain='globex-demo.example']", text: "à prouver")
      expect(page).to have_content("_arc-seuil.globex-demo.example")
    end
    expect_accessible("rôles, connexion unique", "[data-testid='sso-settings']")
    with_tenant(acme) { expect(SsoProvider.sole.client_secret).to eq("secret-de-test") }
  end

  it "se connecte en SAML : le fournisseur poste l'assertion signée, la page d'Arc Seuil la relaie et ouvre la session" do
    with_tenant(acme) { SsoProvider.destroy_all }
    saml_idp = FakeSaml::Idp.new(name: "acme")
    configure_saml!(acme, saml_idp)
    with_tenant(acme) { create(:group_role_mapping, group_dn: "saml:grp-reception", role: Role.built_in.find_by!(key: "reception")) }
    page.driver.with_playwright_page do |playwright|
      playwright.route("#{saml_idp.sso_url}*", lambda do |route, request|
        data = saml_idp.read_request(request.url)
        saml = saml_idp.response_for(data, groups: [ "grp-reception" ], attributes: { "http://schemas.microsoft.com/identity/claims/displayname" => [ "Bea Keller" ] })
        form = %(<form method="post" action="#{ERB::Util.h(data[:acs])}"><input type="hidden" name="SAMLResponse" value="#{saml}">) +
               %(<input type="hidden" name="RelayState" value="#{ERB::Util.h(data[:relay_state])}"><button>Accepter</button></form>)
        route.fulfill(status: 200, contentType: "text/html", body: %(<!doctype html><html lang="fr"><title>Fournisseur</title><main>#{form}</main></html>))
      end)
    end
    visit "/app/session/new"
    fill_in "Adresse professionnelle", with: "bea.keller@acme.example"
    click_button "Continuer avec la connexion unique"
    click_button "Accepter"
    expect(page).to have_css("[data-testid='signed-in']", text: "Bea Keller")
    expect(User.find_by!(login: "bea.keller@acme.example").source).to eq("sso")
  end
end
