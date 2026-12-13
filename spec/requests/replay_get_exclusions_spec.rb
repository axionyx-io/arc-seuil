# frozen_string_literal: true

require "rails_helper"
require_relative "../isolation/dataset"

# Exigences couvertes : DISP-02 (décision d'Axionyx du 28/11, b). Une lecture GET dont la réponse se perd en route
# (TypeError de fetch) est rejouée UNE fois par app/frontend/lib/api.ts, SAUF les routes GET qui écrivent au journal
# d'audit ou ont un autre effet de bord (marquer « lu », consommer un lien, export journalisé, envoi, travail en file…).
# Liste d'exclusion : app/frontend/lib/replay_get_exclusions.json, source unique lue par api.ts et par cette spec.
#
# Preuve, sur TOUTES les routes GET de /app, /api/v1, /kiosk, /visit (Rails.application.routes) :
# 1. analyse statique (Prism) : depuis l'action, le code atteignable (méthodes du contrôleur, de ses ancêtres de
#    app/, et méthodes des constantes appelées : CrossTenant::*, services, modèles, lib/) est parcouru ; un appel à
#    Seuil::Audit.record, une écriture (update, save, create, destroy, touch, perform_later, deliver…) ou une méthode
#    « ! » non résolue est un effet. Elle voit les branches que l'appel ne prend pas (CSV, PDF, multi-entités…).
# 2. appel réel (sous l'administrateur d'Acme SA sur ses propres enregistrements, accueil commun partagé avec une
#    évacuation ouverte ; kiosque activé, jeton d'API, liens visiteur) en JSON, CSV et PDF : toute requête SQL
#    d'écriture (hors horodatages techniques), tout Seuil::Audit.record, e-mail remis, travail mis en file ou diffusion
#    temps réel est un effet. Chaque variante est envoyée DEUX fois (le rejeu lui-même) et le nombre de lignes de CHAQUE
#    table de la base (tables métier, journal d'audit, sessions…) est compté avant le premier envoi et après le second :
#    une ligne de plus ou de moins est un effet (28/11).
# 3. second passage : administrateur des DEUX entités, Globex SA choisie, sur les
#    enregistrements de Globex, Wallet Apple et Google configurés (les branches que le premier passage ne prend pas).
# 4. couverture : chaque ligne du corps de chaque action GET rejouable (non exclue) est
#    exécutée par les deux passages et par les branches ajoutées (parcours de connexion, annuaire injoignable, assistant,
#    Wi-Fi à l'écran, vidéo de sécurité, hôte, aperçu Wallet simulé), elles aussi en double appel observé ;
#    une ligne non exécutée fait échouer la spec (donner la variante, ou exclure la route du rejeu).
# Toute route qui a un effet doit être exclue ; toute exclusion doit couvrir au moins une route qui a un effet.
# L'analyse statique suit aussi les rappels (hérités, en bloc) et les appels dynamiques ; elle est prouvée rouge sur des
# contrôleurs pièges (spec/fixtures/replay_trap_controllers.rb) ; ses entrées relues (ReplayStaticScan::REVIEWED_*)
# doivent toutes servir.
# Contre-épreuve : SEUIL_REPLAY_ROUTE_FACTICE=app,visit ajoute deux routes GET
# que personne n'a classées ; la liste des routes étant GÉNÉRÉE depuis Rails.application.routes, la spec doit rougir :
# /app/route_factice (appelée d'office par le balayage de /app : lecture journalisée non exclue) et
# /visit/route_factice/:token (hors des appels de la spec : non classée).
if (factice = ENV["SEUIL_REPLAY_ROUTE_FACTICE"].to_s).present? # « app », « visit » ou les deux (« app,visit »)
  Rails.application.routes.routes.size # routes chargées avant l'ajout
  Rails.application.routes.disable_clear_and_finalize = true
  Rails.application.routes.draw do
    get "/app/route_factice", to: "app/watchlist_entries#index" if factice.include?("app")
    get "/visit/route_factice/:token", to: "guest/wallets#preview" if factice.include?("visit")
  end
  Rails.application.routes.disable_clear_and_finalize = false
end

RSpec.describe "Rejeu d'une lecture GET dont la réponse s'est perdue (liste d'exclusion)", :isolation, :midday, :roles, type: :request do
  exclusions_file = Rails.root.join("app/frontend/lib/replay_get_exclusions.json")
  exclusions = JSON.parse(File.read(exclusions_file)).fetch("exclusions")
  matrix = YAML.safe_load_file(Rails.root.join("spec/security/route_matrix.yml")).fetch("routes")
               .transform_values { |v| v.is_a?(Hash) ? v : { "perm" => v } }
  registry = YAML.safe_load_file(Rails.root.join("spec/isolation/routes.yml"), symbolize_names: true).fetch(:routes).index_by { |e| e[:route] }

  # Même règle qu'api.ts : chemin seul (sans requête), comparé aux motifs (syntaxe commune JavaScript / Ruby).
  excluded = ->(path) { exclusions.any? { |e| Regexp.new(e.fetch("pattern")).match?(path) } }
  # Chemin type d'une route : chaque paramètre remplacé par un identifiant plausible (public_id, jeton).
  sample = ->(path) { path.gsub(/:([a-z_]+)/) { "x#{Regexp.last_match(1).delete('_')}0a1" } }

  get_routes = Rails.application.routes.routes.filter_map do |r|
    next unless r.verb == "GET" && r.defaults[:controller]

    path = r.path.spec.to_s.sub("(.:format)", "")
    next unless path.start_with?("/app", "/api/v1", "/kiosk", "/visit")

    { route: "GET #{path}", path: path, controller: r.defaults[:controller], action: r.defaults[:action] }
  end.uniq { |r| r[:route] }

  # --- 2. Appel réel -------------------------------------------------------------------------------------------------
  # Horodatages techniques, sans conséquence au second envoi : dernière vue d'une tablette, dernier usage d'un jeton.
  technical = { "kiosks" => %w[last_seen_at updated_at], "api_tokens" => %w[last_used_at updated_at] }.freeze
  define_method(:technical_updates) { technical }

  let(:ctx) { IsolationDataset.build(self) }
  let(:acme) { ctx[:acme] }
  let(:globex) { ctx[:globex] }
  let(:hall) { ctx[:hall] }
  let(:acme_site) { ctx[:sites][acme] }
  let(:acme_kiosk) { create(:kiosk, site: acme_site, name: "Tablette Acme") }
  let(:globex_kiosk) { create(:kiosk, site: ctx[:sites][globex], name: "Tablette Globex") }
  let(:ended_evacuations) { {} }
  let(:pass) { { side: :acme } }
  let(:audit_calls) { [] }
  let(:dynamic) { Hash.new { |h, k| h[k] = [] } }
  let(:statuses) { Hash.new { |h, k| h[k] = [] } }

  # Entité du passage : Acme SA (premier passage) ou Globex SA (second passage).
  def side = pass[:side]
  def own_tenant = ctx[side]
  def own_site = ctx[:sites][own_tenant]
  def own_kiosk = side == :acme ? acme_kiosk : globex_kiosk
  def own(model) = ctx[:records].fetch(model).public_send(side)

  def ended_evacuation
    ended_evacuations[side] ||= with_tenant(own_tenant) do
      create(:evacuation, site: own_site, started_at: 2.hours.ago, ended_at: 1.hour.ago, report: { "present" => 0 })
    end
  end

  def own_record(model_name)
    case model_name
    when "Kiosk" then own_kiosk
    when "Tenant" then own_tenant
    when "Site" then own_site
    else own(model_name.constantize)
    end
  end

  def resolve(spec)
    return spec unless spec.is_a?(String) && spec.match?(/\A[A-Za-z_]+:[a-z_.]+\z/)

    source, chain = spec.split(":", 2)
    record = source == "ended_evacuation" ? ended_evacuation : own(source.constantize)
    chain.split(".").reduce(record) { |r, m| r.public_send(m) }
  end

  # Chemin et paramètres d'une route de /app sur un enregistrement de l'entité du passage (comme route_matrix_spec.rb).
  def app_request(path, entry, options)
    entry ||= {}
    params = (entry[:body] || {}).deep_dup.deep_merge((options["params"] || {}).deep_symbolize_keys.transform_values { |v| resolve(v) })
    (options["use"] || {}).each { |name, spec| path = path.sub(/:#{name}\b/, resolve(spec).to_s) }
    (entry[:path_params] || {}).each do |name, chain|
      record = own(entry[:model].constantize)
      path = path.sub(":#{name}", chain.split(".").reduce(record) { |r, m| r.public_send(m) }.to_s)
    end
    path = path.sub(/:id\b/, own_record(entry[:model]).public_send(entry[:param]).to_s) if path.match?(/:id\b/)
    path = path.sub(":evacuation_id", own(Evacuation).public_id)
    params[entry[:globex_param].to_s.split(".").last.to_sym] = own_record(entry[:model]).public_send(entry[:param]) if entry[:globex_param]
    [ path, params ]
  end

  # Accueil commun partagé par les deux entités, un présent de chacune, une évacuation ouverte : les lectures
  # inter-entités (registre, présents, urgence, appel nominal) y prennent leur branche journalisée.
  def prepare!
    map_groups!(acme)
    [ acme, globex ].each do |tenant|
      with_tenant(tenant) do
        hall.site_tenant_for(tenant).update_settings!(shared_registry: true, employee_presence: true)
        visit = create(:visit, site: hall, purpose: "Accueil commun")
        create(:check_in, visit: visit, site: hall, visitor: create(:visitor, last_name: "Présent #{tenant.slug}"))
      end
    end
    with_tenant(acme) { create(:evacuation, site: hall, started_at: 5.minutes.ago) }
    { acme: acme, globex: globex }.each do |key, tenant|
      pass[:side] = key
      with_tenant(tenant) do
        own_site.site_tenant_for(tenant).update_settings!(employee_presence: true)
        own_site.site_tenant_for(tenant).generate_wifi_passphrase!
        pdf = -> { { io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: "fichier.pdf", content_type: "application/pdf" } }
        own_site.access_plan.attach(**pdf.call)
        own_site.site_tenant_for(tenant).logo.attach(io: StringIO.new(fake_png), filename: "logo.png", content_type: "image/png")
        own(Policy).document.attach(**pdf.call)
        own(VisitorDocument).file.attach(**pdf.call)
        own(Parcel).label_photo.attach(io: StringIO.new(fake_jpeg), filename: "etiquette.jpg", content_type: "image/jpeg")
        own(Parcel).signature.attach(io: StringIO.new(fake_png), filename: "signature.png", content_type: "image/png")
        check_in = own(CheckIn)
        check_in.photo.attach(io: StringIO.new(fake_jpeg), filename: "photo.jpg", content_type: "image/jpeg") if check_in.respond_to?(:photo)
      end
      own_kiosk
    end
    pass[:side] = :acme
  end

  # Effets observés pendant un appel : écritures SQL, journal d'audit, e-mails, diffusions temps réel.
  def observe(audit_calls)
    writes = []
    callback = lambda do |*, payload|
      sql = payload[:sql].to_s
      next unless sql.match?(/\A\s*(INSERT|UPDATE|DELETE|REPLACE)\b/i)
      next if payload[:name].to_s.match?(/SCHEMA|TRANSACTION/)

      table = sql[/\A\s*(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM|REPLACE\s+INTO)\s+`?(\w+)`?/i, 1]
      columns = sql.scan(/`(\w+)`\s*=/).flatten.uniq
      allowed = technical_updates[table]
      next if sql.match?(/\A\s*UPDATE/i) && allowed && (columns - [ table ] - allowed - %w[id]).empty?

      writes << "SQL #{sql.split.first.upcase} #{table}"
    end
    broadcasts = []
    cable = ->(*, payload) { broadcasts << "diffusion #{payload[:broadcasting]}" }
    enqueue = ->(*, payload) { broadcasts << "travail en file #{payload[:job].class.name}" }
    mails = ActionMailer::Base.deliveries.size
    before_audit = audit_calls.size
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      ActiveSupport::Notifications.subscribed(cable, "broadcast.action_cable") do
        ActiveSupport::Notifications.subscribed(enqueue, /\Aenqueue(_at|_all)?\.active_job\z/) { yield }
      end
    end
    effects = writes + broadcasts
    effects += audit_calls[before_audit..].map { |a| "audit #{a}" }
    effects << "e-mail" if ActionMailer::Base.deliveries.size > mails
    effects.uniq
  end

  define_method(:get_routes) { get_routes }

  # Toutes les tables de la base de l'application (métier, journal d'audit, sessions, techniques).
  def row_tables = pass[:tables] ||= ActiveRecord::Base.connection.tables - %w[schema_migrations ar_internal_metadata]

  # Nombre de lignes de chaque table de la base (une requête).
  def row_counts
    sql = row_tables.map { |t| "SELECT '#{t}', COUNT(*) FROM `#{t}`" }.join(" UNION ALL ")
    ActiveRecord::Base.connection.select_rows(sql).to_h { |table, count| [ table, count.to_i ] }
  end

  # Un appel observé, envoyé DEUX fois comme le rejeu : statut, effets et lignes ajoutées ou retirées, rangés sous la route.
  def probe(route, path, params, headers)
    before = row_counts
    2.times do
      Rack::Attack.cache.store.clear
      effects = observe(audit_calls) do
        get path, params: params, headers: headers
        statuses[route] << response.status
      rescue ActionView::MissingTemplate, ActionController::UnknownFormat => e
        statuses[route] << e.class.name.demodulize # format non servi par la route : aucun effet à observer
      end
      dynamic[route].concat(effects)
    end
    after = row_counts
    dynamic[route].concat(after.filter_map { |table, n| "lignes #{table} #{format('%+d', n - before[table])}" if n != before[table] })
  end

  def routes_under(prefix) = get_routes.select { |r| r[:path].start_with?(prefix) }

  # Back-office : JSON (ou HTML), CSV, PDF, puis sur l'accueil commun (branches inter-entités) ; copie hors ligne.
  def sweep_app!(matrix, registry)
    sign_in("b.keller")
    if side == :acme
      get "/app", headers: { "Accept" => "text/html" } # entité choisie une fois pour toutes (session.tenant_selected)
    else
      post "/app/tenant_selections", params: { tenant_id: own_tenant.public_id } # administrateur des deux entités
      expect(response).to have_http_status(:found)
    end
    routes_under("/app").each do |r|
      options = matrix.fetch(r[:route], {})
      path, params = app_request(r[:path], registry[r[:route]], options)
      hall_params = params.merge(site: hall.public_id)
      variants = [ [ params, options["format"] == "html" ? "text/html" : "application/json" ], [ params.merge(format: "csv"), "text/csv" ],
                   [ params.merge(format: "pdf"), "application/pdf" ], [ hall_params, "application/json" ],
                   [ hall_params.merge(format: "pdf"), "application/pdf" ] ]
      variants << [ hall_params.merge(format: "pdf", offline: "1"), "application/pdf" ] if r[:path] == "/app/emergency"
      variants.each { |variant, accept| probe(r[:route], path, variant, { "Accept" => accept }) }
    end
  end

  # API (jeton Bearer de l'entité).
  def sweep_api!
    token = with_tenant(own_tenant) { ApiToken.issue!(tenant: own_tenant, name: "Rejeu", scopes: %w[read]) }.last
    routes_under("/api/v1").each do |r|
      probe(r[:route], r[:path].sub(":id", own_site.public_id), {}, { "Authorization" => "Bearer #{token}", "Accept" => "application/json" })
    end
  end

  # Liens visiteur (lien de signature, pass Wallet) et téléphone du visiteur (KIO-14).
  def sweep_guest!
    visit_visitor = own(VisitVisitor)
    link_token = with_tenant(own_tenant) { VisitLink.issue!(visit: visit_visitor.visit, visitor: visit_visitor.visitor, purpose: "sign", uses: 5) }.last
    wallet_token = Seuil::SealedToken.generate(:wallet, { "id" => visit_visitor.public_id, "t" => own_tenant.public_id },
                                               purpose: WalletPass::LINK_PURPOSE, expires_at: 1.day.from_now)
    probe("GET /visit/:token", "/visit/#{link_token}", {}, { "Accept" => "text/html" })
    %w[apple google preview].each do |kind|
      probe("GET /visit/wallet/:token/#{kind}", "/visit/wallet/#{wallet_token}/#{kind}", {}, { "Accept" => "text/html" })
    end
    probe("GET /visit/kiosk", "/visit/kiosk", { token: KioskRemoteSession.issue!(own_kiosk).last }, { "Accept" => "text/html" })
    probe("GET /visit/privacy/:id", "/visit/privacy/#{own_tenant.public_id}", { locale: "de" }, { "Accept" => "text/html" }) # RGPD-03
  end

  # Kiosque activé d'Acme : passage du jour sur son site pour l'étiquette et le Wi-Fi (jeton de sortie), aperçu.
  def sweep_kiosk!
    post "/kiosk/activate", params: { code: own_kiosk.issue_activation_code! }
    check_in = with_tenant(own_tenant) { create(:check_in, visit: create(:visit, site: own_site), site: own_site) }
    departure = with_tenant(own_tenant) { QrToken.departure(check_in) }
    preview = with_tenant(own_tenant) { KioskPreview.issue(tenant: own_tenant, site: own_site, visitor_type: own(VisitorType)) }.first
    # Tablette simulée du Studio (V2-17/18) : son propre jeton (clé :kiosk_design), sinon le refus journalisé serait compté.
    design = KioskPreview.issue_design(tenant: own_tenant, site: own_site).first
    routes_under("/kiosk").each do |r|
      accept = r[:path].match?(%r{/kiosk(/activate|/preview/.*|/design/.*)?\z}) ? "text/html" : "application/json"
      token = r[:path].start_with?("/kiosk/design/") ? design : preview
      probe(r[:route], r[:path].sub(":token", token.to_s), { tenant: own_tenant.public_id, q: "Gian", kind: "logo", token: departure }, { "Accept" => accept })
    end
  end

  def describe_effects(flagged) = flagged.map { |r, found| "#{r[:route]}\n    #{found.join("\n    ")}" }

  it "lit une liste d'exclusion bien formée, dont chaque motif couvre au moins une route GET" do
    expect(exclusions).to all(include("pattern", "reason"))
    dead = exclusions.reject { |e| get_routes.any? { |r| Regexp.new(e["pattern"]).match?(sample.call(r[:path])) } }
    expect(dead.map { |e| e["pattern"] }).to eq([]), "motifs qui ne couvrent aucune route GET : #{dead.map { |e| e['pattern'] }}"
    # Une route GET sans effet ne doit pas être exclue par mégarde : le témoin (GET /app/hosts, cas de la démo) reste rejoué.
    expect(excluded.call("/app/hosts")).to be(false)
  end

  # Routes à effet (statique et appel réel) qui ne sont pas exclues, et preuve qu'aucune exclusion n'est de complaisance.
  def judge_routes(static, exclusions, excluded, sample, exclusions_file)
    flagged = get_routes.filter_map do |r|
      found = static[r[:route]].map { |s| "statique : #{s}" } + dynamic[r[:route]].uniq.map { |d| "appel : #{d}" }
      [ r, found ] if found.any?
    end
    if ENV["SEUIL_REPLAY_REPORT"] == "1"
      puts "\nRoutes GET à effet (#{flagged.size}) :\n#{describe_effects(flagged).join("\n")}"
      puts "\nStatuts observés :\n#{statuses.map { |k, v| "#{k} #{v.uniq.join(',')}" }.join("\n")}"
    end
    missing = describe_effects(flagged.reject { |r, _| excluded.call(sample.call(r[:path])) })
    expect(missing).to eq([]), "routes GET à effet absentes de #{exclusions_file.relative_path_from(Rails.root)} :\n#{missing.join("\n")}"
    flagged
  end

  def static_effects
    ReplayStaticScan.reset_reviewed!
    get_routes.to_h { |r| [ r[:route], ReplayStaticScan.effects("#{r[:controller]}_controller".camelize.constantize, r[:action].to_sym) ] }
  end

  def spy_audit!
    allow(Seuil::Audit).to receive(:record).and_wrap_original { |original, action, **options| (audit_calls << action.to_s) && original.call(action, **options) }
  end

  def sweep_all!(matrix, registry)
    sweep_app!(matrix, registry)
    sweep_api!
    sweep_guest!
    sweep_kiosk!
  end

  # b.keller (groupe des administrateurs d'Acme) devient aussi administrateur de Globex SA.
  def admin_of_both!
    map_groups!(globex)
    with_tenant(globex) do
      GroupRoleMapping.find_or_create_by!(group_dn: "cn=Seuil-Admins,ou=groups,dc=acme,dc=example", role: Role.built_in.find_by!(key: "admin"))
    end
  end

  # Wallet Apple et Google configurés (certificat autosigné, comme spec/requests/guest/wallets_spec.rb).
  def configure_wallet!
    [ acme, globex ].each { |tenant| tenant.update!(wallet_pass: true) } # V2-8 : pass activé par l'entité (coupé par défaut)
    key = OpenSSL::PKey::RSA.new(2048)
    cert = OpenSSL::X509::Certificate.new.tap do |c|
      c.version = 2
      c.serial = 1
      c.subject = c.issuer = OpenSSL::X509::Name.parse("CN=Test")
      c.public_key = key.public_key
      c.not_before = 1.day.ago
      c.not_after = 1.year.from_now
      c.sign(key, OpenSSL::Digest.new("SHA256"))
    end
    allow(WalletPass::Apple).to receive(:config).and_return(
      WalletPass::Apple::Config.new(pass_type_id: "pass.example.seuil", team_id: "TEAM000001", certificate: cert, key: key, wwdr: cert)
    )
    allow(WalletPass::Google).to receive(:config).and_return(
      WalletPass::Google::Config.new(issuer_id: "3388000000000000000", service_account: "seuil@example.iam.gserviceaccount.com", key: key)
    )
  end

  it "exclut chaque route GET qui journalise ou a un effet de bord (analyse statique et appel réel, deux envois)" do
    static = static_effects
    prepare!
    spy_audit!
    sweep_all!(matrix, registry)

    flagged = judge_routes(static, exclusions, excluded, sample, exclusions_file)
    # Pas d'exclusion de complaisance : chaque motif couvre au moins une route GET à effet.
    expect(exclusions.reject { |e| flagged.any? { |r, _| Regexp.new(e["pattern"]).match?(sample.call(r[:path])) } }.map { |e| e["pattern"] }).to eq([])
    # Témoins : l'appel réel voit l'audit d'une lecture journalisée et la ligne qu'elle ajoute au journal ; l'analyse
    # statique, l'effet d'une branche non prise.
    expect(dynamic["GET /app/watchlist"]).to include("audit watchlist.viewed", a_string_matching(/\Alignes audit_events \+\d+\z/))
    expect(static["GET /app/export_links"].join).to include("consume!")
    # Chaque route GET a été appelée (aucune oubliée), chaque appel deux fois.
    expect(get_routes.map { |r| r[:route] } - statuses.keys).to eq([])
    expect(statuses.values).to all(satisfy { |list| list.size.even? })
    # Entrées relues de l'analyse statique : toutes servent (aucune périmée ne masquerait un effet futur).
    reviewed = ReplayStaticScan::REVIEWED_METHODS.keys + ReplayStaticScan::REVIEWED_DYNAMIC.keys + ReplayStaticScan::TECHNICAL.keys.map(&:to_s)
    expect(reviewed - ReplayStaticScan.reviewed).to eq([])
  end

  it "second passage : administrateur des deux entités, Globex SA choisie, Wallet configuré (deux envois, lignes comptées)" do
    prepare!
    admin_of_both!
    configure_wallet!
    pass[:side] = :globex
    spy_audit!
    sweep_all!(matrix, registry)

    judge_routes(static_effects, exclusions, excluded, sample, exclusions_file)
    # Le passage a bien lieu dans Globex SA (entité choisie, administrateur) : lecture journalisée vue, fiches servies.
    expect(dynamic["GET /app/watchlist"]).to include("audit watchlist.viewed")
    expect(audit_calls).to include("session.tenant_selected")
    expect(statuses["GET /app/visits/:id"]).to include(200)
    expect(statuses["GET /visit/wallet/:token/apple"]).to all(eq(200)) # branche Wallet configuré prise (pass signé)
    expect(statuses["GET /visit/wallet/:token/google"]).to all(eq(302))
    expect(get_routes.map { |r| r[:route] } - statuses.keys).to eq([])
  end

  # Lignes exécutables (couverture de lignes de Ruby) du corps de l'action d'une route.
  def action_lines(route)
    method = "#{route[:controller]}_controller".camelize.constantize.instance_method(route[:action].to_sym)
    file, line = method.source_location
    node = ReplayStaticScan.def_node(file, line)
    first, last = node.location.start_line, node.location.end_line
    # La ligne du « def » est exécutée au chargement du fichier, jamais à l'appel (sauf méthode d'une seule ligne).
    [ file, (first == last ? first..last : (first + 1)..last) ]
  end

  def lines_of(entry) = (entry.is_a?(Hash) ? entry[:lines] : entry) || []

  # Lignes de chaque action GET rejouable (non exclue) que les deux passages, deux envois chacun, n'ont pas exécutées.
  def uncovered_replayable(before, after, excluded, sample)
    get_routes.reject { |r| excluded.call(sample.call(r[:path])) }.filter_map do |r|
      file, range = action_lines(r)
      was = lines_of(before[file])
      now = lines_of(after[file])
      missed = range.select { |l| now[l - 1] && now[l - 1] <= was[l - 1].to_i }
      "#{r[:route]} (#{file.delete_prefix("#{Rails.root}/")}) : lignes #{missed.join(', ')}" if missed.any?
    end
  end

  # Branches que les deux passages ne prennent pas, sur Acme SA, chacune par le même double appel
  # observé (effets et lignes comptées) : pages du parcours de connexion, annuaire injoignable, assistant, QR de
  # présence, Wi-Fi affiché à l'écran, vidéo de sécurité, accueil d'un hôte, aperçu Wallet simulé.
  def login!(login)
    post "/app/session", params: { session: { login: login, password: SignInHelpers::FAKE_PASSWORDS.fetch("acme") } }
  end

  def user(login) = User.find_by!(login: login)

  def sweep_session_branches!
    reset!
    probe("GET /app/session/new", "/app/session/new", {}, { "Accept" => "text/html" }) # sans session
    login!("a.martin")
    reset!
    Authentication::Totp.enroll!(user("a.martin"), ROTP::Base32.random)
    acme.update!(two_factor_required: true) # second facteur exigé par l'entité
    login!("a.martin") # compte enrôlé : code attendu
    probe("GET /app/session/otp", "/app/session/otp", {}, { "Accept" => "text/html" })
    reset!
    login!("c.rossi") # compte non enrôlé : enrôlement imposé
    probe("GET /app/session/enroll", "/app/session/enroll", {}, { "Accept" => "text/html" })
    acme.update!(two_factor_required: false)
    reset!
  end

  def sweep_state_branches!
    login!("d.favre")
    get "/app", headers: { "Accept" => "text/html" } # entité choisie hors mesure
    probe("GET /app", "/app", {}, { "Accept" => "text/html" }) # hôte : pas de copie hors ligne de l'urgence
    reset!
    sign_in("b.keller")
    post "/app/tenant_selections", params: { tenant_id: acme.public_id } # administrateur des deux entités depuis le 2e passage
    with_tenant(acme) do
      NotificationPreference.find_or_initialize_by(user: user("d.favre")).update!(delegate_user: user("b.keller"), delegated_at: Time.current)
      own(VisitorType).safety_video.attach(io: StringIO.new("\x00\x00\x00\x18ftypmp42"), filename: "securite.mp4", content_type: "video/mp4")
    end
    probe("GET /app/visits/new", "/app/visits/new", {}, { "Accept" => "application/json" }) # assistant de d.favre
    shown, hidden = with_tenant(acme) do
      %w[screen email].map do |delivery|
        check_in = create(:check_in, visit: create(:visit, site: own_site), site: own_site)
        create(:wifi_credential, check_in: check_in, delivery: delivery)
        check_in
      end
    end
    probe("GET /app/check_ins/:id/wifi", "/app/check_ins/#{shown.public_id}/wifi", {}, { "Accept" => "application/json" })
    post "/kiosk/activate", params: { code: create(:kiosk, site: own_site, name: "Tablette des branches").issue_activation_code! }
    expect(response).to have_http_status(:found)
    [ shown, hidden ].each do |check_in|
      token = with_tenant(acme) { QrToken.departure(check_in) }
      probe("GET /kiosk/wifi", "/kiosk/wifi", { tenant: acme.public_id, token: token }, { "Accept" => "application/json" })
    end
    probe("GET /kiosk/safety/video", "/kiosk/safety/video", { tenant: acme.public_id, visitor_type: own(VisitorType).public_id }, { "Accept" => "*/*" })
    allow(WalletPass).to receive(:simulated?).and_return(true)
    sweep_guest!
  end

  # Annuaire injoignable : les recherches de personnes répondent 503 (dernière étape : le bouchon reste posé).
  def sweep_directory_down!
    allow_any_instance_of(TenantDirectory).to receive(:search).and_raise(Seuil::Adapters::Directory::Base::Unavailable) # rubocop:disable RSpec/AnyInstance
    %w[/app/hosts /app/preferences/colleagues /app/parcels/recipients /app/admin/hosts].each do |path|
      probe("GET #{path}", path, { q: "Gian" }, { "Accept" => "application/json" })
    end
  end

  # Le double appel prouve l'absence d'effet pour les branches qu'il prend ; la couverture de
  # lignes prouve qu'il les prend TOUTES. Chaque ligne de chaque action GET rejouable doit être exécutée par les deux
  # passages (Acme seul, puis administrateur des deux entités sur Globex avec Wallet configuré), sinon la route est
  # exclue du rejeu ou la spec lui donne la variante qui l'exécute.
  it "exécute chaque ligne de chaque action GET rejouable pendant les deux passages (couverture de lignes)" do
    expect(Coverage.running?).to be(true), "couverture de Ruby arrêtée (SimpleCov) : la contre-épreuve ne peut pas être faite"
    prepare!
    before = Coverage.peek_result
    sweep_all!(matrix, registry)
    reset!
    admin_of_both!
    configure_wallet!
    pass[:side] = :globex
    sweep_all!(matrix, registry)
    pass[:side] = :acme
    sweep_session_branches!
    sweep_state_branches!
    sweep_directory_down!
    after = Coverage.peek_result
    # Les branches ajoutées sont jugées comme les passages : toute route GET à effet doit être exclue.
    judge_routes(static_effects, exclusions, excluded, sample, exclusions_file)
    # Liste GÉNÉRÉE (Rails.application.routes × replay_get_exclusions.json) : toute route GET doit être appelée par la
    # spec (puis couverte) ou exclue ; une route nouvelle que personne n'a classée fait rougir la spec.
    unclassified = get_routes.reject { |r| excluded.call(sample.call(r[:path])) }.map { |r| r[:route] } - statuses.keys
    expect(unclassified).to eq([]), "routes GET non classées (ni exclues, ni appelées) : #{unclassified.join(', ')}"
    uncovered = uncovered_replayable(before, after, excluded, sample)
    if ENV["SEUIL_REPLAY_REPORT"] == "1"
      puts "\nActions GET rejouables : #{get_routes.count { |r| !excluded.call(sample.call(r[:path])) }}, non couvertes : #{uncovered.size}"
    end
    expect(uncovered).to eq([]), "actions GET rejouables non couvertes (#{uncovered.size}) :\n#{uncovered.join("\n")}"
  end

  it "voit rouge un effet caché derrière send, public_send à nom calculé, &:symbole, un rappel hérité ou en bloc", :aggregate_failures do
    require Rails.root.join("spec/fixtures/replay_trap_controllers").to_s
    stub_const("ReplayStaticScan::ROOTS", ReplayStaticScan::ROOTS + [ "#{Rails.root.join('spec/fixtures')}/" ])
    scan = ->(action) { ReplayStaticScan.effects(ReplayTrap::ReadsController, action).join(" | ") }
    expect(scan.call(:literal_send)).to include("touch")
    expect(scan.call(:computed_send)).to include("appel dynamique", "public_send")
    expect(scan.call(:symbol_block)).to include("&:destroy!")
    expect(scan.call(:inherited_callback)).to include("update_all")
    expect(scan.call(:block_callback)).to include("touch_all")
    expect(scan.call(:clean)).to eq("")
  end

  it "ne laisse aucune lecture GET du kiosque consommer la session du téléphone (claim_remote_session, relue)" do
    get_actions = get_routes.select { |r| r[:path].start_with?("/kiosk") }.map { |r| [ "#{r[:controller]}_controller".camelize.constantize, r[:action] ] }
    expect(get_actions.count { |klass, _| klass < KioskApp::BaseController }).to be > 5
    expect(get_actions.select { |klass, action| klass < KioskApp::BaseController && klass.remote_consuming.include?(action) }).to eq([])
  end
end
