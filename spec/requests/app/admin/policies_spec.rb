# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : règlements (ADM-07)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:globex_policy) { with_tenant(globex) { create(:policy, kind: "internal", title_i18n: { "fr" => "Charte Globex" }) } }
  let(:pdf) { Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4 sécurité"), "application/pdf", original_filename: "securite.pdf") }

  before { map_groups!(acme) }

  def audit_actions = with_tenant(acme) { AuditEvent.pluck(:action) }

  it "crée un règlement, crée la version 2 en changeant le texte et la journalise" do
    sign_in("b.keller")
    post "/app/admin/policies", params: { policy: { kind: "safety", validity_days: 180, title_i18n: { fr: "Sécurité", de: "Sicherheit" },
                                                    body_i18n: { fr: "# Casque\nPort **obligatoire**", de: "Helmpflicht" } }, document: pdf }
    expect(response).to have_http_status(:created)
    v1 = response.parsed_body["policy"]
    expect(v1).to include("version" => 1, "active" => true, "document" => "securite.pdf")
    expect(v1.dig("preview", "fr")).to include(%(<h2 class="rt-h1">Casque</h2>), "<strong>obligatoire</strong>")

    patch "/app/admin/policies/#{v1['public_id']}", params: { policy: { body_i18n: { fr: "Casque et gilet", de: "Helm und Weste" } } }
    v2 = response.parsed_body["policy"]
    expect(v2).to include("version" => 2, "active" => true, "document" => "securite.pdf", "validity_days" => 180)
    get "/app/admin/policies"
    expect(response.parsed_body["policies"].map { |p| [ p["version"], p["active"] ] }).to eq([ [ 2, true ], [ 1, false ] ])
    expect(response.parsed_body["current"]).to eq("safety" => v2["public_id"])
    # La liste date chaque version (« Créée le », « Remplacée le »).
    expect(response.parsed_body["policies"].map { |p| Time.iso8601(p["created_at"]) }).to all(be_within(1.minute).of(Time.current))
    expect(audit_actions).to include("policy.created").and(satisfy { |a| a.count("policy.created") == 2 })
  end

  it "sert le PDF dans la langue demandée et le document de sécurité déposé" do
    policy = with_tenant(acme) { create(:policy, kind: "safety", active: true) }
    sign_in("b.keller")
    get "/app/admin/policies/#{policy.public_id}/pdf", params: { lang: "de" }
    expect(response.media_type).to eq("application/pdf")
    expect(response.headers["Content-Disposition"]).to include("-de.pdf")
    patch "/app/admin/policies/#{policy.public_id}", params: { document: pdf }
    get "/app/admin/policies/#{policy.public_id}/document"
    expect(response.body).to start_with("%PDF-1.4")
  end

  it "refuse un document qui n'est pas un PDF, ou joint à un autre règlement que la sécurité" do
    internal = with_tenant(acme) { create(:policy, kind: "internal") }
    safety = with_tenant(acme) { create(:policy, kind: "safety") }
    sign_in("b.keller")
    patch "/app/admin/policies/#{internal.public_id}", params: { document: pdf }
    expect(response).to have_http_status(:unprocessable_content)
    html = Rack::Test::UploadedFile.new(StringIO.new("<html>"), "application/pdf", original_filename: "x.pdf")
    patch "/app/admin/policies/#{safety.public_id}", params: { document: html }
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "désactive puis réactive une version, et refuse un texte sans français" do
    policy = with_tenant(acme) { create(:policy, kind: "privacy", active: true) }
    sign_in("b.keller")
    patch "/app/admin/policies/#{policy.public_id}", params: { policy: { active: false } }
    expect(response.parsed_body.dig("policy", "active")).to be(false)
    patch "/app/admin/policies/#{policy.public_id}", params: { policy: { active: true } }
    expect(response.parsed_body.dig("policy", "active")).to be(true)
    expect(audit_actions).to include("policy.activated")
    post "/app/admin/policies", params: { policy: { kind: "internal", title_i18n: { de: "Nur Deutsch" }, body_i18n: { de: "Text" } } }
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "ne touche jamais un règlement de Globex et refuse chaque route à la réception" do
    sign_in("b.keller")
    %w[/ /pdf /document].each do |suffix|
      get "/app/admin/policies/#{globex_policy.public_id}#{suffix.delete_suffix('/')}"
      expect(response).to have_http_status(:not_found)
    end
    patch "/app/admin/policies/#{globex_policy.public_id}", params: { policy: { validity_days: 1 } }
    expect(response).to have_http_status(:not_found)
    delete "/app/session"
    sign_in("a.martin")
    own = with_tenant(acme) { create(:policy) }
    [ [ :get, "/app/admin/policies" ], [ :post, "/app/admin/policies" ], [ :get, "/app/admin/policies/#{own.public_id}" ],
      [ :patch, "/app/admin/policies/#{own.public_id}" ], [ :get, "/app/admin/policies/#{own.public_id}/pdf" ] ].each do |verb, path|
      public_send(verb, path, params: { policy: { validity_days: 2 } })
      expect(response.status).to be_in([ 403, 404 ]), "#{verb} #{path} → #{response.status}"
    end
    expect(own.reload.validity_days).to eq(365)
  end

  it "ne modifie jamais sur place une version signée : titre, document ou retrait du document donnent n+1 (relecture b04)" do
    v1 = with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité" }) }
    sign_in("b.keller")
    patch "/app/admin/policies/#{v1.public_id}", params: { document: pdf }
    expect(response.parsed_body.dig("policy", "version")).to eq(1) # jamais signée : sur place
    with_tenant(acme) { create(:signature, policy: v1) }
    patch "/app/admin/policies/#{v1.public_id}", params: { policy: { title_i18n: { fr: "Sécurité renforcée" } } }
    v2 = response.parsed_body["policy"]
    expect(v2).to include("version" => 2, "title" => "Sécurité renforcée", "document" => "securite.pdf")
    expect(v1.reload).to have_attributes(title: "Sécurité", active: false)
    with_tenant(acme) { create(:signature, policy: Policy.find_by!(public_id: v2["public_id"])) }
    patch "/app/admin/policies/#{v2['public_id']}", params: { remove_document: "1" }
    expect(response.parsed_body["policy"]).to include("version" => 3, "document" => nil)
    expect(with_tenant(acme) { Policy.find_by!(public_id: v2["public_id"]).document }).to be_attached
    event = with_tenant(acme) { AuditEvent.where(action: "policy.created").order(:id).to_a[-2] }
    expect([ event.before_data["title"], event.after_data["title"] ]).to eq([ { "fr" => "Sécurité" }, { "fr" => "Sécurité renforcée" } ])
  end

  it "répond 409, pas 500, si le premier règlement d'un type est créé deux fois en même temps" do
    sign_in("b.keller")
    allow(Policy).to receive(:create!).and_raise(ActiveRecord::RecordNotUnique)
    post "/app/admin/policies", params: { policy: { kind: "internal", title_i18n: { fr: "Charte" }, body_i18n: { fr: "Texte" } } }
    expect(response).to have_http_status(:conflict)
  end
end
