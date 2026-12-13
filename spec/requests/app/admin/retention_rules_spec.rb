# frozen_string_literal: true

require "rails_helper"

# ADM-12 : écran de conservation (durées bornées, effet de chaque règle, aperçu), purge à la demande en job,
# administrateur seulement, changements journalisés.
RSpec.describe "Conservation des données (ADM-12)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "liste les règles avec leurs bornes et leur effet, les modifie dans les bornes, et met une purge en file" do
    sign_in("b.keller")
    get "/app/admin/retention_rules", as: :json
    rules = response.parsed_body["rules"].index_by { |r| r["data_type"] }
    expect(rules.transform_values { |r| r["effect"] }).to include("visits" => "purge", "signatures" => "kept", "watchlist" => "review")
    expect(rules["visits"]).to include("days" => 365, "min" => 30)
    expect(response.parsed_body["preview"]).to include("signatures" => "kept")
    patch "/app/admin/retention_rules/visits", params: { retention_rule: { days: 5 } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    patch "/app/admin/retention_rules/visits", params: { retention_rule: { days: 180 } }, as: :json
    expect(response).to have_http_status(:no_content)
    post "/app/admin/retention_rules/purge", as: :json
    expect([ response.status, SolidQueue::Job.where(class_name: "RetentionPurgeJob").exists? ]).to eq([ 202, true ])
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("retention_rule.updated", "purge.executed")
  end

  it "est réservé à l'administrateur" do
    sign_in("c.rossi")
    get "/app/admin/retention_rules", as: :json
    expect(response).to have_http_status(:forbidden)
  end

  # Audit de recette du 17/11 : l'état dit si la purge demandée est en cours, passée, ou n'a pas abouti.
  it "dit qu'une purge demandée est en cours, puis passée, ou qu'elle n'a pas abouti au bout de 10 minutes" do
    sign_in("b.keller")
    post "/app/admin/retention_rules/purge", as: :json
    get "/app/admin/retention_rules", as: :json
    expect(response.parsed_body.slice("purge_pending", "purge_stalled")).to eq("purge_pending" => true, "purge_stalled" => false)
    travel 1.second
    with_tenant(acme) { RetentionPurge.new.run! }
    get "/app/admin/retention_rules", as: :json
    expect(response.parsed_body.slice("purge_pending", "purge_stalled")).to eq("purge_pending" => false, "purge_stalled" => false)
    travel 1.second
    post "/app/admin/retention_rules/purge", as: :json
    travel 11.minutes
    get "/app/admin/retention_rules", as: :json
    expect(response.parsed_body.slice("purge_pending", "purge_stalled")).to eq("purge_pending" => false, "purge_stalled" => true)
  end
end
