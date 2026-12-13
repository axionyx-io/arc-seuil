# frozen_string_literal: true

require "rails_helper"

# SEC-01 / SEC-03 : liste de surveillance par entité, pour watchlist.manage seulement (administrateur et sécurité,
# CDC §4.1), 404 neutre pour les autres ; chaque lecture et modification journalisée sans nom ; champs chiffrés ;
# revue annuelle. Méta-test : toute route de la liste doit être exercée ici et produire une ligne d'audit.
RSpec.describe "Liste de surveillance (SEC-01, SEC-03)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:entry) { with_tenant(acme) { create(:watchlist_entry, first_name: "Ivan", last_name: "Interdit", company: "Fraude SA", reason: "Vol de matériel") } }
  let(:alert) { with_tenant(acme) { create(:watchlist_alert, watchlist_entry: entry) } }
  let(:other_alert) { with_tenant(acme) { create(:watchlist_alert, watchlist_entry: entry) } }
  let!(:globex_entry) { with_tenant(globex) { create(:watchlist_entry, last_name: "GLOBEX-CANARY") } }
  # Chaque route de la liste, appelée une fois ; la clé est « VERBE /chemin » comme dans config/routes.rb.
  let(:exercised) do
    {
      "GET /app/watchlist" => -> { get "/app/watchlist", as: :json },
      "POST /app/watchlist" => -> { post "/app/watchlist", params: { watchlist_entry: { last_name: "Nouveau", kind: "vip" } }, as: :json },
      "GET /app/watchlist/:id" => -> { get "/app/watchlist/#{entry.public_id}", as: :json },
      "PATCH /app/watchlist/:id" => -> { patch "/app/watchlist/#{entry.public_id}", params: { watchlist_entry: { reason: "Revu" } }, as: :json },
      "PUT /app/watchlist/:id" => -> { put "/app/watchlist/#{entry.public_id}", params: { watchlist_entry: { kind: "banned" } }, as: :json },
      "POST /app/watchlist/:id/review" => -> { post "/app/watchlist/#{entry.public_id}/review", as: :json },
      "GET /app/watchlist_alerts" => -> { get "/app/watchlist_alerts", as: :json },
      "GET /app/watchlist_alerts/:id" => -> { get "/app/watchlist_alerts/#{alert.public_id}", as: :json },
      "POST /app/watchlist_alerts/:id/confirm" => -> { post "/app/watchlist_alerts/#{alert.public_id}/confirm", as: :json },
      "POST /app/watchlist_alerts/:id/clear" => -> { post "/app/watchlist_alerts/#{other_alert.public_id}/clear", as: :json },
      "DELETE /app/watchlist/:id" => -> { delete "/app/watchlist/#{entry.public_id}", as: :json }
    }
  end

  before { map_groups!(acme) }

  def audit_actions = CrossTenant::AuditTrail.events_for(acme).map(&:action)
  def audit_text = CrossTenant::AuditTrail.events_for(acme).map { |e| [ e.before, e.after ].compact.join }.join


  it "méta-test : chaque route de la liste est exercée ici et laisse une ligne d'audit, sans nom" do
    declared = Rails.application.routes.routes.filter_map do |route|
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      "#{route.verb} #{path}" if path.start_with?("/app/watchlist")
    end
    expect(exercised.keys).to match_array(declared)
    sign_in("c.rossi")
    exercised.each do |route, call|
      before_count = CrossTenant::AuditTrail.events_for(acme).size
      call.call
      expect(response.status).to be < 300, route
      expect(CrossTenant::AuditTrail.events_for(acme).size).to be > before_count, "#{route} sans audit"
    end
    expect(audit_text).not_to include("Interdit", "Ivan", "Fraude", "Vol de", "Nouveau")
  end

  it "montre la liste et les fiches à la sécurité et à l'administrateur, jamais celles de Globex" do
    sign_in("c.rossi")
    get "/app/watchlist", as: :json
    expect(response.parsed_body["entries"].pluck("last_name")).to eq([ "Interdit" ])
    expect(response.body).not_to include("GLOBEX-CANARY")
    get "/app/watchlist/#{globex_entry.public_id}", as: :json
    expect(response).to have_http_status(:not_found)
    delete "/app/session"
    sign_in("b.keller")
    get "/app/watchlist", as: :json
    expect(response).to have_http_status(:ok)
  end

  it "répond 404 neutre à la réception et à l'hôte, sans rien journaliser comme lecture" do
    %w[a.martin d.favre].each do |login|
      sign_in(login)
      get "/app/watchlist", as: :json
      expect(response).to have_http_status(:not_found)
      get "/app/watchlist/#{entry.public_id}", as: :json
      expect(response).to have_http_status(:not_found)
      post "/app/watchlist", params: { watchlist_entry: { last_name: "X", kind: "vip" } }, as: :json
      expect(response).to have_http_status(:not_found)
      delete "/app/session"
    end
    expect(audit_actions).not_to include("watchlist.viewed")
  end

  it "chiffre les champs en base et signale les entrées à revoir après un an" do
    raw = WatchlistEntry.connection.select_one("SELECT last_name, reason, company FROM watchlist_entries WHERE id = #{entry.id}")
    expect(raw.values.join).not_to include("Interdit", "Vol de", "Fraude")
    with_tenant(acme) { entry.update_columns(reviewed_at: 400.days.ago) } # rubocop:disable Rails/SkipsModelValidations
    sign_in("c.rossi")
    get "/app/watchlist", as: :json
    expect(response.parsed_body).to include("due" => 1)
    post "/app/watchlist/#{entry.public_id}/review", as: :json
    expect(response.parsed_body.dig("entry", "due")).to be(false)
  end
end
