# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §3.2 l. 123-124 (suspension d'un compte impayé) — garde : la suspension bloque ce qui AJOUTE
# ou ÉTEND, jamais ce qui RETIRE un accès, efface une donnée personnelle ou sert la sécurité des personnes (G5 Axionyx
# du 14/11 10h09, revues Axionyx et Axionyx de 75b7118). Chaque route d'écriture de /app est classée dans
# l'une des trois familles (jamais 402 sous suspension) ou suspendue (402) ; la liste de la spec doit être celle du
# contrôleur, si bien qu'une famille élargie ou réduite sans la spec échoue, et toute nouvelle route y passe.
RSpec.describe "Suspension : classement de chaque route d'écriture du back-office", :roles do
  # 1. Sécurité des personnes (contrôleurs entiers).
  def self.safety = %w[app/emergency app/evacuations app/roll_calls app/check_ins app/badges app/employee_presence
                       app/watchlist_alerts app/sessions app/sso app/tenant_selections app/admin/site_staff]

  # 2. Retraits d'accès : toute suppression, et les révocations nommées.
  def self.revocations = { "app/kiosks" => %w[revoke], "app/admin/directory_syncs" => %w[create] }

  # 1 bis. Actions de sécurité dans un contrôleur autrement suspendu (ajout d'une personne INTERDITE à la liste de
  # surveillance ; un VIP reste suspendu, vérifié par spec/requests/app/suspension_spec.rb).
  def self.safety_actions = { "app/watchlist_entries" => %w[create] }

  # 3. Effacement d'une personne (RGPD-04).
  def self.erasure = %w[app/admin/data_subjects]

  # Suspendus (ajout ou extension) : tout contrôleur d'écriture qui n'est pas d'une famille DOIT être nommé ici ; un
  # contrôleur nouveau, absent des quatre listes, fait échouer la spec jusqu'à ce qu'il soit classé.
  # app/admin/rich_texts (V2 point 15) : images et aperçu de l'éditeur, au service d'écrans eux-mêmes suspendus.
  def self.suspended
    %w[
      app/admin/demo_invitations app/admin/demo_outages app/admin/email_templates app/admin/form_fields app/invitations app/scheduled_exports app/admin/group_role_mappings app/admin/policies app/approvals
      app/admin/previews app/admin/kiosk_design_sessions app/admin/kiosk_layouts app/admin/kiosk_releases app/admin/journeys app/admin/rescue_unlocks app/admin/rich_texts app/admin/retention_rules app/admin/two_factor_resets app/admin/role_assignments app/admin/roles app/admin/sites
      app/admin/sso_domains app/admin/sso_providers app/admin/tenants app/admin/visitor_types
      app/admin/webhooks app/api_tokens app/parcels app/preferences app/visitor_corrections app/visitors app/visits
      app/watchlist_entries
    ]
  end

  def self.never_suspended?(verb, controller, action)
    verb == "DELETE" || safety.include?(controller) || erasure.include?(controller) ||
      revocations.fetch(controller, []).include?(action) || safety_actions.fetch(controller, []).include?(action)
  end

  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }
  after { Seuil::Extensions.reset! }

  def write_routes
    Rails.application.routes.routes.filter_map do |route|
      verb = route.verb.to_s
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      controller = route.defaults[:controller].to_s
      next unless path.start_with?("/app/") && controller.start_with?("app/") && verb.match?(/\A(POST|PATCH|PUT|DELETE)\z/)

      [ verb, path, controller, route.defaults[:action].to_s ]
    end.uniq
  end

  it "garde les mêmes familles que le contrôleur" do
    expect(App::BaseController::SUSPENSION_SAFETY).to match_array(self.class.safety)
    expect(App::BaseController::SUSPENSION_ERASURE).to match_array(self.class.erasure)
    expect(App::BaseController::SUSPENSION_REVOCATIONS).to eq(self.class.revocations)
    expect(App::BaseController::SUSPENSION_SAFETY_ACTIONS).to eq(self.class.safety_actions)
    expect(App::BaseController::SUSPENSION_DISABLES.keys).to match_array(%w[app/admin/webhooks app/admin/sso_providers])
  end

  it "classe chaque contrôleur d'écriture de /app (famille ou suspendu)" do
    known = self.class.safety + self.class.erasure + self.class.revocations.keys + self.class.suspended
    writers = write_routes.map { |route| route[2] }.uniq
    expect(writers.sort - known).to eq([])
    # Revue de 8054083 (LOW) : la liste des suspendus ne nomme que des contrôleurs qui écrivent vraiment.
    expect(self.class.suspended - writers).to eq([])
  end

  it "laisse la connexion SSO ouverte, mais suspend tout ajout ou extension du fournisseur SSO et de ses domaines" do
    sign_in("b.keller")
    Seuil::Extensions.register(:billing, Module.new { def self.suspended?(_tenant) = true })
    extends = [ [ :patch, "/app/admin/sso_provider" ], [ :post, "/app/admin/sso_provider/refresh" ],
                [ :post, "/app/admin/sso_provider/domains" ], [ :post, "/app/admin/sso_provider/domains/#{SecureRandom.uuid}/verify" ] ]
    statuses = extends.map do |verb, path|
      process(verb, path, params: { site: site.public_id }, as: :json)
      [ path, response.status ]
    end
    expect(statuses).to all(satisfy { |_path, status| status == 402 })
    patch "/app/admin/sso_provider", params: { sso_provider: { enabled: false } }, as: :json
    expect(response).not_to have_http_status(:payment_required) # désactiver : un retrait (C17)
    patch "/app/admin/sso_provider", params: { sso_provider: { enabled: false, issuer: "https://idp.example" } }, as: :json
    expect(response).to have_http_status(:payment_required) # désactiver ET changer un champ : suspendu
    webhook = "/app/admin/webhooks/#{SecureRandom.uuid}"
    patch webhook, params: { webhook: { active: false } }, as: :json
    expect(response).not_to have_http_status(:payment_required)
    patch webhook, params: { webhook: { active: false }, rotate_secret: true }, as: :json
    expect(response).to have_http_status(:payment_required) # une rotation de secret n'est pas un retrait
    patch "#{webhook}?rotate_secret=1", params: { webhook: { active: false } }, as: :json
    expect(response).to have_http_status(:payment_required) # ni dans la chaîne de requête (revue de 15721e6)
    delete "/app/admin/sso_provider", as: :json
    expect(response).not_to have_http_status(:payment_required) # retrait : jamais bloqué
    post "/app/sso", params: { email: "d.favre@acme.example" }
    expect(response).not_to have_http_status(:payment_required) # connexion : jamais bloquée
  end

  it "ne suspend jamais un retrait, un effacement ni la sécurité des personnes, et suspend tout le reste (402)" do
    sign_in("b.keller")
    Seuil::Extensions.register(:billing, Module.new { def self.suspended?(_tenant) = true })
    routes = write_routes
    expect(routes.map(&:first)).to include("DELETE", "POST", "PATCH")
    wrong = routes.filter_map do |verb, path, controller, action|
      # Connexion et déconnexion (session, SSO) : jamais suspendues (famille 1, vérifiée par le contrôleur), mais un appel
      # sans paramètres valides rend la page de connexion ou termine la session de l'exemple.
      next if %w[app/sessions app/sso].include?(controller)

      # Ajout à la liste de surveillance : jamais suspendu pour une personne interdite seulement (spec de suspension).
      body = { site: site.public_id }
      body[:watchlist_entry] = { last_name: "Test", kind: "banned" } if controller == "app/watchlist_entries"
      process(verb.downcase.to_sym, path.gsub(/:[a-z_]+/) { SecureRandom.uuid }, params: body, as: :json)
      suspended = response.status == 402
      "#{verb} #{path} (#{controller}##{action}) → #{response.status}" if self.class.never_suspended?(verb, controller, action) == suspended
    end
    expect(wrong).to eq([]), "\n#{wrong.join("\n")}"
  end
end
