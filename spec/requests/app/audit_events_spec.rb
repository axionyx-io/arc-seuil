# frozen_string_literal: true

require "rails_helper"
require "csv"

# ADM-10 / SECU-06 : journal d'audit de l'entité, filtrable (compte, action, période), export CSV ; l'administrateur
# voit tout le journal de son entité, la sécurité ses propres actions (§4.1) ; jamais une autre entité.
RSpec.describe "Journal d'audit (ADM-10)", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      Seuil::Audit.record("settings.changed", actor: "=HYPERLINK(\"http://x\")", subject: acme, after: { "champ" => "valeur" })
      Seuil::Audit.record("site.updated", actor: "ancien", subject: acme, occurred_at: 40.days.ago)
    end
    with_tenant(globex) { Seuil::Audit.record("settings.changed", actor: "GLOBEX-CANARY", subject: globex) }
  end

  def actions_of(body) = body["events"].pluck("action")

  it "montre à l'administrateur tout le journal de son entité, filtré par action, compte et période, jamais Globex" do
    sign_in("b.keller")
    get "/app/audit_events", as: :json
    expect(response.body).not_to include("GLOBEX-CANARY")
    expect(actions_of(response.parsed_body)).to include("settings.changed", "site.updated", "session.tenant_selected")
    get "/app/audit_events", params: { action_name: "session." }, as: :json
    expect(actions_of(response.parsed_body).uniq).to all(start_with("session."))
    get "/app/audit_events", params: { actor: "b.keller" }, as: :json
    expect(response.parsed_body["events"].pluck("actor").uniq).to eq([ "b.keller" ])
    get "/app/audit_events", params: { from: 10.days.ago.to_date.iso8601, to: Date.current.iso8601 }, as: :json
    expect(actions_of(response.parsed_body)).not_to include("site.updated")
    expect(response.parsed_body["events"].first).not_to have_key("id") # jamais d'id séquentiel
  end

  # ADM-10, SECU-06, §7.5 (tour du CDC du 28/11, lot B) : « Site : <identifiant interne> » à l'écran ; le serveur nomme
  # les sites de l'ENTITÉ cités dans la page (jamais un site d'une autre entité), le journal stocké reste inchangé.
  it "nomme les sites de l'entité cités dans la page, jamais ceux d'une autre entité" do
    hall = create(:site, name: "Hall Lausanne", tenants: [ acme ])
    foreign = create(:site, name: "GLOBEX-SITE", tenants: [ globex ])
    with_tenant(acme) do
      Seuil::Audit.record("visit.created", subject: acme, after: { "site" => hall.public_id, "copied_from" => foreign.public_id,
                                                                     "visitor_type" => create(:visitor_type, key: "contractor").key })
    end
    sign_in("b.keller")
    get "/app/audit_events", params: { action_name: "visit.created" }, as: :json
    expect(response.parsed_body["site_names"]).to eq(hall.public_id => "Hall Lausanne")
    expect(response.parsed_body["visitor_type_names"].keys).to eq([ "contractor" ])
    expect(response.parsed_body.dig("events", 0, "after")).to include("site" => hall.public_id)
    expect(response.body).not_to include("GLOBEX-SITE")
  end

  it "ne montre à la sécurité que ses propres actions ; l'hôte n'y a pas accès" do
    sign_in("c.rossi")
    get "/app/audit_events", as: :json
    expect(response.parsed_body["events"].pluck("actor").uniq).to eq([ "c.rossi" ])
    expect(response.parsed_body["exportable"]).to be(false)
    get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601 }
    expect(response).to have_http_status(:forbidden)
    delete "/app/session"
    sign_in("d.favre")
    get "/app/audit_events", as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it "exporte en CSV (formules neutralisées, période bornée), journalise l'export, et vérifie la chaîne" do
    sign_in("b.keller")
    get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601 }
    expect(response.media_type).to eq("text/csv")
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.body).to include("'=HYPERLINK").and(include("Compte"))
    expect(response.body).not_to include("GLOBEX-CANARY")
    get "/app/audit_events.csv", params: { from: 2.years.ago.to_date.iso8601, to: Date.current.iso8601 }
    expect(response.parsed_body).to eq("error" => "period_too_long")
    statuses = [ {}, { from: 1.day.ago.to_date.iso8601 } ].map { |params| get("/app/audit_events.csv", params: params) && response.status }
    expect(statuses).to eq([ 422, 422 ]) # début et fin obligatoires (fin absente : 500 avant la G5 PC1)
    export = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "export.created" }
    expect(export.after_data).to include("type" => "audit", "format" => "csv")
    get "/app/audit_events/verification", as: :json
    expect(response.parsed_body).to include("ok" => true)
  end

  it "cache la liste de surveillance (actions, e-mails d'alerte) à un lecteur du journal sans watchlist.manage (G5 PC1)" do
    reader = create(:user, login: "z.auditeur", name: "Auditeur")
    with_tenant(acme) do
      create(:role_assignment, user: reader, role: create(:role, tenant: acme, key: "audit", permissions: %w[audit.read_all]))
      Seuil::Audit.record("watchlist_alert.raised", actor: "watchlist", subject: acme, after: { "alert" => "x" })
      notification = Notification.create!(channel: "email", recipient: "secu@acme.example", template: "security_mailer.watchlist_alert",
                                          locale: "fr", status: "queued")
      Seuil::Audit.record("notification.queued", subject: notification, after: { "template" => notification.template })
      context = AuthContext.new(reader, acme)
      visible = WatchlistVisibility.audit_scope(AuditEventPolicy::Scope.new(context, AuditEvent).resolve)
      Seuil::Audit.record("wifi.purged", actor: "maintenance", subject: nil, after: { "count" => 1 }) # événement sans sujet
      visible = WatchlistVisibility.audit_scope(AuditEventPolicy::Scope.new(context, AuditEvent).resolve)
      expect(visible.pluck(:action)).not_to include("watchlist_alert.raised", "notification.queued")
      expect(visible.pluck(:action)).to include("wifi.purged") # un NOT (a AND b) à NULL le faisait disparaître
      expect(AuditEvent.pluck(:action)).to include("watchlist_alert.raised", "notification.queued")
    end
  end

  # Audit neutre du 26/11 : « CSV en UTC alors que l'écran est en heure locale » : heures du fuseau du site par défaut.
  it "date les lignes du CSV dans le fuseau du site, comme l'écran" do
    create(:site, tenants: [ acme ], time_zone: "Europe/Zurich")
    sign_in("b.keller")
    today = Time.current.in_time_zone("Europe/Zurich").to_date # jours du fuseau du site (contrôle final du 28/11)
    get "/app/audit_events.csv", params: { from: (today - 1).iso8601, to: today.iso8601 }
    # Date au format de la langue, heure du site (cadre d'Axionyx du 28/11 : plus d'ISO dans l'export).
    local = Time.current.in_time_zone("Europe/Zurich").strftime("%d/%m/%Y %H:%M")
    expect(response.body).to include(local)
    # Dernière colonne : horodatage ISO 8601 avec le décalage du site (jugement d'Axionyx du 28/11, 20h16).
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";")
    expect(rows.first.last).to eq("Horodatage (ISO 8601)")
    expect(rows.drop(1).map(&:last)).to all(match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\+0[12]:00\z/))
    expect(response.body).not_to match(/T\d\d:\d\d:\d\dZ|\+00:00/)
  end

  it "limite les exports du journal en débit (comme ceux des présents)" do
    sign_in("b.keller")
    statuses = Array.new(11) do
      get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601 }
      response.status
    end
    expect(statuses.last).to eq(429)
  end

  # Audit de recette du 17/11 : les connexions, écrites dans la chaîne globale avant le choix d'une
  # entité, étaient invisibles et le filtre « session.login » rendait toujours 0. Le journal de l'entité montre celles de
  # ses membres seulement (jamais un compte d'une autre entité, jamais un identifiant inconnu).
  it "montre les connexions et les échecs de connexion des membres de l'entité, filtrables, jamais ceux d'une autre" do
    map_groups!(globex)
    sign_in("a.martin") # devient membre d'Acme (rôles de ses groupes à sa première connexion)
    delete "/app/session"
    post "/app/session", params: { session: { login: "a.martin", password: "faux-mot-de-passe" } }
    post "/app/session", params: { session: { login: "inconnu.total", password: "faux" } }
    sign_in("f.dubois", slug: "globex") # membre de Globex seulement
    delete "/app/session"
    sign_in("b.keller")
    get "/app/audit_events", params: { action_name: "session.login" }, as: :json
    expect(response.parsed_body["events"].pluck("actor")).to include("b.keller")
    get "/app/audit_events", params: { action_name: "session." }, as: :json
    rows = response.parsed_body["events"].map { |e| [ e["action"], e["actor"] ] }
    expect(rows).to include([ "session.login_failed", "a.martin" ], [ "session.login", "b.keller" ])
    expect(rows.map(&:last)).not_to include("f.dubois", "inconnu.total")
    expect(response.body).not_to include("GLOBEX-CANARY")
  end

  it "montre à la sécurité ses propres connexions seulement" do
    sign_in("b.keller")
    delete "/app/session"
    sign_in("c.rossi")
    get "/app/audit_events", params: { action_name: "session.login" }, as: :json
    expect(response.parsed_body["events"].pluck("actor").uniq).to eq([ "c.rossi" ])
  end

  # G5 Axionyx de 30f6dd5b (LOW) : « tout le journal » dépend de audit.read_all, jamais du droit d'exporter.
  it "montre tout le journal, connexions des membres comprises, à audit.read_all même sans le droit d'exporter" do
    sign_in("a.martin")
    delete "/app/session"
    allow_any_instance_of(AuditEventPolicy).to receive(:export?).and_return(false) # rubocop:disable RSpec/AnyInstance
    sign_in("b.keller")
    get "/app/audit_events", params: { action_name: "session.login" }, as: :json
    expect(response.parsed_body["events"].pluck("actor")).to include("a.martin", "b.keller")
  end
end
