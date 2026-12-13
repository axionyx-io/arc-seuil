# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : INT-09 (connexion unique), SECU-10 (LOW de seuil-secu10 du 14/11 : qui règle le fournisseur
# d'identité pourrait se connecter lui-même sous un autre compte de l'entité ; risque accepté et nommé, détection à
# coût faible décidée par Axionyx : chaque changement de fournisseur ou de domaine est journalisé ET annoncé par
# e-mail à tous les AUTRES administrateurs actifs de l'entité), NOT-04 (contenu minimal)
RSpec.describe "Connexion unique : alerte quatre yeux aux autres administrateurs", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:idp) { FakeOidc::Idp.new(name: "acme") }
  let(:settings) { { enabled: true, issuer: idp.issuer, client_id: idp.client_id, client_secret: "s3cret-de-l-application", groups_claim: "groups" } }
  let(:admin_role) { Role.built_in.find_by!(key: "admin") }

  before do
    map_groups!(acme)
    assign(acme, create(:user, login: "a.autre", email: "a.autre@acme.example"), admin_role)
    assign(acme, create(:user, login: "c.tiers", email: "c.tiers@acme.example"), admin_role)
    map_groups!(globex)
    assign(acme, create(:user, login: "r.accueil", email: "r.accueil@acme.example"), Role.built_in.find_by!(key: "reception"))
    assign(acme, create(:user, login: "parti", email: "parti@acme.example", active: false), admin_role)
    assign(globex, create(:user, login: "g.admin", email: "g.admin@globex.example"), admin_role)
  end

  def assign(tenant, user, role)
    with_tenant(tenant) { RoleAssignment.create!(user: user, role: role, source: "manual") }
    user
  end

  def alerts = with_tenant(acme) { Notification.where(template: "admin_mailer.sso_changed").order(:id).to_a }

  def alerts_since(count) = alerts.drop(count).map(&:recipient).sort

  it "chaque réglage, ajout, preuve ou retrait part aux AUTRES administrateurs actifs de l'entité, jamais à l'auteur" do
    sign_in("b.keller")
    others = %w[a.autre@acme.example c.tiers@acme.example]

    patch "/app/admin/sso_provider", params: { sso_provider: settings }, as: :json
    expect(response).to have_http_status(:ok)
    expect(alerts_since(0)).to eq(others)

    post "/app/admin/sso_provider/domains", params: { domain: "acme.example" }, as: :json
    domain = response.parsed_body
    expect(alerts_since(2)).to eq(others)

    dns = instance_double(Resolv::DNS, :timeouts= => nil, close: nil)
    allow(Resolv::DNS).to receive(:new).and_return(dns)
    record = instance_double(Resolv::DNS::Resource::IN::TXT, strings: [ domain["txt_value"] ])
    allow(dns).to receive(:getresources).and_return([ record ])
    post "/app/admin/sso_provider/domains/#{domain["id"]}/verify", as: :json
    expect(alerts_since(4)).to eq(others)

    delete "/app/admin/sso_provider/domains/#{domain["id"]}", as: :json
    delete "/app/admin/sso_provider", as: :json
    expect(alerts_since(6)).to eq((others * 2).sort)
    expect(with_tenant(globex) { Notification.where(template: "admin_mailer.sso_changed").count }).to eq(0)

    # Chaque changement est aussi dans le journal de l'entité (auteur lisible là, pas dans l'e-mail).
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action) & %w[sso.configured sso.domain_added sso.domain_verified sso.domain_removed sso.removed])
      .to eq(%w[sso.configured sso.domain_added sso.domain_verified sso.domain_removed sso.removed])
  end

  it "un réglage renvoyé à l'identique ne déclenche pas d'alerte ; un vrai changement, si" do
    sign_in("b.keller")
    patch "/app/admin/sso_provider", params: { sso_provider: settings }, as: :json
    count = alerts.size
    patch "/app/admin/sso_provider", params: { sso_provider: settings.merge(client_secret: "") }, as: :json
    expect(alerts.size).to eq(count)
    patch "/app/admin/sso_provider", params: { sso_provider: settings.merge(groups_claim: "roles", client_secret: "") }, as: :json
    expect(alerts.size).to eq(count + 2)
  end

  it "seule personne active à administrer : l'alerte lui revient avec le rappel d'en nommer un second" do
    with_tenant(acme) { RoleAssignment.where(user: User.where(login: %w[a.autre c.tiers])).delete_all }
    sign_in("b.keller")
    patch "/app/admin/sso_provider", params: { sso_provider: settings }, as: :json
    expect(alerts.map(&:recipient)).to eq(%w[b.keller@acme.example])
    mail = with_tenant(acme) do
      AdminMailer.with(tenant: acme, change: "configured", domain: nil, at: Time.current.iso8601, sole: true).sso_changed.message
    end
    expect(mail.text_part.decoded).to include("la seule personne active à administrer l'entité") # forme inclusive
  end

  it "une preuve d'opérateur (console) n'a pas d'auteur dans l'entité : tous les administrateurs actifs sont prévenus" do
    provider = with_tenant(acme) { create(:sso_provider) }
    with_tenant(acme) { provider.domains.create!(domain: "acme.example") }
    Rails.application.load_tasks if Rake::Task.tasks.none? { |t| t.name == "seuil:sso:verify_domain" }
    Rake::Task["seuil:sso:verify_domain"].reenable
    expect { Rake::Task["seuil:sso:verify_domain"].invoke("acme", "acme.example") }.to output(/prouvé/).to_stdout
    expect(alerts.map(&:recipient).sort).to eq(%w[a.autre@acme.example c.tiers@acme.example])
  end

  it "contenu minimal : nature du changement, domaine, heure ; ni auteur, ni émetteur, ni secret, dans les trois langues" do
    expected = { "fr" => "domaine de connexion ajouté", "de" => "Anmeldedomäne hinzugefügt", "en" => "sign-in domain added" }
    expected.each do |locale, text|
      mail = with_tenant(acme) do
        I18n.with_locale(locale) do
          AdminMailer.with(tenant: acme, change: "domain_added", domain: "acme.example", at: Time.current.iso8601).sso_changed.message
        end
      end
      body = mail.text_part.decoded + mail.html_part.decoded
      expect(body).to include(text, "acme.example")
      expect(body).not_to include("b.keller", "Beat Keller", idp.issuer, "s3cret")
    end
  end
end
