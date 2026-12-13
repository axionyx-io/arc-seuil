# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §3.2 l. 123-124 (quotas et suspension d'un compte impayé, point d'extension :billing) : une entité
# suspendue par la facturation est en lecture seule au back-office, mais la liste d'urgence, l'évacuation et l'appel
# nominal restent ouverts, ainsi que l'arrivée, le départ et la présence des employés qui tiennent la liste juste ; sans moteur Cloud, rien n'est jamais suspendu.
RSpec.describe "Suspension d'une entité par la facturation (point d'extension Cloud)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }
  after { Seuil::Extensions.reset! }

  def suspend!(tenant)
    Seuil::Extensions.register(:billing, Module.new { define_singleton_method(:suspended?) { |t| t.id == tenant.id } })
  end

  it "met l'entité suspendue en lecture seule, sans jamais couper l'évacuation ni l'appel nominal" do
    sign_in("c.rossi")
    suspend!(acme)
    get "/app/emergency", params: { site: site.public_id }, as: :json
    expect(response).to have_http_status(:ok)
    post "/app/evacuations", params: { site: site.public_id, drill: true }, as: :json
    expect(response).to have_http_status(:created)
    patch "/app/watchlist/#{SecureRandom.uuid}", params: { watchlist_entry: { last_name: "Test" } }, as: :json
    expect(response).to have_http_status(:payment_required)
    expect(response.parsed_body["details"].first).to include("liste d'urgence")
    # Ajouter une personne interdite : sécurité des personnes, jamais suspendu.
    post "/app/watchlist", params: { watchlist_entry: { last_name: "Test", kind: "banned" } }, as: :json
    expect(response).not_to have_http_status(:payment_required)
    post "/app/watchlist", params: { watchlist_entry: { last_name: "Test", kind: "vip" } }, as: :json
    expect(response).to have_http_status(:payment_required) # un VIP n'est pas la sécurité des personnes
  end

  it "laisse ouvert ce qui tient la liste d'urgence juste : arrivée et départ au poste d'accueil, présence des employés" do
    sign_in("c.rossi")
    suspend!(acme)
    post "/app/employee_presence/arrive", params: { site: site.public_id }, as: :json
    expect(response).not_to have_http_status(:payment_required)
    post "/app/check_ins", params: { site: site.public_id }, as: :json
    expect(response).not_to have_http_status(:payment_required)
  end

  it "refuse un site de plus que l'abonnement (402), jamais en Community" do
    sign_in("b.keller")
    params = { site: { name: "Acme — dépôt", time_zone: "Europe/Zurich" } }
    Seuil::Extensions.register(:billing, Module.new do
      def self.suspended?(_tenant) = false
      def self.quota_reached?(_tenant, resource) = resource == :sites
    end)
    expect { post "/app/admin/sites", params: params, as: :json }.not_to change(Site, :count)
    expect(response).to have_http_status(:payment_required)
    expect(response.parsed_body["details"].first).to include("abonnement")
    Seuil::Extensions.reset!
    post "/app/admin/sites", params: params, as: :json
    expect(response).to have_http_status(:created)
  end

  it "ne suspend rien sans moteur Cloud (édition Community)" do
    sign_in("c.rossi")
    post "/app/watchlist", params: { watchlist_entry: { last_name: "Test", kind: "banned" } }, as: :json
    expect(response).not_to have_http_status(:payment_required)
  end
end
