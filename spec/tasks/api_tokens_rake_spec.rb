# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : INT-08 (jetons de l'API par entité, ADR-0020), SECU-06 (émission et révocation journalisées) ;
# procédure de docs/api.md. Le jeton en clair n'est affiché qu'une fois et n'est jamais stocké ni journalisé.
RSpec.describe "Tâches seuil:api_tokens (docs/api.md)", type: :request do
  let!(:acme) { create(:tenant, :acme) }

  before { Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:api_tokens:issue") }

  def run(task, *args)
    Rake::Task[task].reenable
    output = StringIO.new
    $stdout = output
    Rake::Task[task].invoke(*args)
    output.string
  ensure
    $stdout = STDOUT
  end

  it "émet un jeton utilisable par l'API, le liste sans le montrer, puis le révoque ; tout est journalisé" do
    printed = run("seuil:api_tokens:issue", "acme", "Intranet", "read", "2027-11-01")
    token = printed[/seuil_\S+/]
    get "/api/v1/ping", headers: { "Authorization" => "Bearer #{token}" }
    expect(response.parsed_body.dig("token", "name")).to eq("Intranet")

    listing = run("seuil:api_tokens:list", "acme")
    expect(listing).to include("Intranet").and include("actif")
    expect(listing).not_to include(token)

    run("seuil:api_tokens:revoke", "acme", "Intranet")
    get "/api/v1/ping", headers: { "Authorization" => "Bearer #{token}" }
    expect(response).to have_http_status(:unauthorized)

    events = ActsAsTenant.with_tenant(acme) { AuditEvent.where(action: %w[api_token.issued api_token.revoked]).order(:id).to_a }
    expect(events.map { |e| [ e.action, e.actor_label ] }).to eq([ [ "api_token.issued", "console" ], [ "api_token.revoked", "console" ] ])
    expect(events.map { |e| [ e.before, e.after ].join }.join).not_to include(token)
    expect(ActsAsTenant.with_tenant(acme) { ApiToken.find_by!(name: "Intranet").expires_at.to_date }).to eq(Date.new(2027, 11, 1))
  end

  it "refuse une entité inconnue ou une portée inconnue sans rien créer" do
    expect { run("seuil:api_tokens:issue", "inconnue", "X", "read") }.to raise_error(SystemExit)
    expect { run("seuil:api_tokens:issue", "acme", "X", "admin") }.to raise_error(SystemExit)
    expect(ActsAsTenant.with_tenant(acme) { ApiToken.count }).to eq(0)
  end
end
