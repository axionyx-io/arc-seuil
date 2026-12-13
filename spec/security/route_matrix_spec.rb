# frozen_string_literal: true

require "rails_helper"
require_relative "../isolation/dataset"

# Exigences couvertes : SECU-10 (matrice des routes du kit de test d'intrusion), ADM-09 (permissions par rôle), SECU-03
# (aucune route du back-office sans session), SECU-05 (kiosque sans jeton d'appareil), SECU-04 (ressource hors portée).
#
# Chaque route de /app est appelée sous chacun des quatre rôles intégrés d'Acme SA, sur un enregistrement d'Acme SA ;
# l'attendu (ouvert ou refusé) est déduit de spec/security/route_matrix.yml et de Seuil::Permissions::BUILT_IN_ROLES.
# Puis chaque route des quatre espaces est appelée sans session, sans jeton ni appareil : jamais ouverte.
# Chaque appel tourne dans un point de sauvegarde annulé : une suppression n'empêche pas l'appel suivant.
# SEUIL_MATRIX_DOC=1 réécrit docs/securite/matrice-routes.md (attendu et statut observé par rôle).
RSpec.describe "Matrice des routes rôle × attendu (SECU-10, ADM-09)", :isolation, :roles, type: :request do
  matrix = YAML.safe_load_file(Rails.root.join("spec/security/route_matrix.yml"))
  registry = YAML.safe_load_file(Rails.root.join("spec/isolation/routes.yml"), symbolize_names: true).fetch(:routes).index_by { |e| e[:route] }
  roles = matrix.fetch("roles")
  routes = matrix.fetch("routes").transform_values { |v| v.is_a?(Hash) ? v : { "perm" => v } }

  denied_statuses = [ 403, 404 ].freeze
  define_method(:matrix_routes) { routes }
  define_method(:denied_statuses) { denied_statuses }
  define_method(:matrix_registry) { registry }

  def self.app_routes
    Rails.application.routes.routes.filter_map do |r|
      next unless r.defaults[:controller]

      path = r.path.spec.to_s.sub("(.:format)", "")
      "#{r.verb} #{path}" if path.start_with?("/app", "/api/v1", "/kiosk", "/visit")
    end.uniq
  end

  it "déclare chaque route de /app dans la matrice, et aucune route disparue" do
    app = self.class.app_routes.select { |r| r.split(" ", 2).last.start_with?("/app") }
    expect(app - routes.keys).to eq([]), "routes de /app absentes de route_matrix.yml : #{(app - routes.keys).join(", ")}"
    expect(routes.keys - app).to eq([]), "routes de route_matrix.yml absentes de l'application : #{(routes.keys - app).join(", ")}"
  end

  it "n'emploie que des permissions connues et des comptes dont les rôles sont ceux de l'annuaire factice" do
    perms = routes.values.flat_map { |v| Array(v["perm"]).flatten } - %w[public session]
    expect(perms - Seuil::Permissions::ALL).to eq([])
    directory = YAML.safe_load_file(Rails.root.join("db/seeds/directory.yml")).fetch("users").index_by { |u| u["login"] }
    group_role = { "Seuil-Admins" => "admin", "Seuil-Reception" => "reception", "Seuil-Security" => "security", "Seuil-Hosts" => "host" }
    roles.each_value do |r|
      keys = directory.fetch(r["login"]).fetch("groups").map { |dn| group_role.fetch(dn[/cn=([^,]+)/, 1]) }
      expect(keys.sort).to eq(r["roles"].sort), r["login"]
    end
  end

  describe "appels sous chaque rôle d'Acme SA" do
    let(:ctx) { IsolationDataset.build(self) }
    let(:acme) { ctx[:acme] }
    let(:acme_kiosk) { create(:kiosk, site: ctx[:sites][acme], name: "Tablette Acme") }
    let(:ended_evacuation) do
      with_tenant(acme) { create(:evacuation, site: ctx[:sites][acme], started_at: 2.hours.ago, ended_at: 1.hour.ago, report: { "present" => 0 }) }
    end

    def acme_value(entry)
      model = entry[:model].constantize
      record = case model.name
      when "Kiosk" then acme_kiosk
      when "Tenant" then acme
      when "Site" then ctx[:sites][acme]
      else ctx[:records].fetch(model).acme
      end
      record.public_send(entry[:param])
    end

    # « Modèle:méthode.chaînée » : lue sur l'enregistrement Acme du jeu de données (ou ended_evacuation) ; sinon littéral.
    def resolve(spec)
      return spec unless spec.is_a?(String) && spec.match?(/\A[A-Za-z_]+:[a-z_.]+\z/)

      source, chain = spec.split(":", 2)
      record = source == "ended_evacuation" ? ended_evacuation : ctx[:records].fetch(source.constantize).acme
      chain.split(".").reduce(record) { |r, m| r.public_send(m) }
    end

    def request_for(route, registry_entry, options)
      verb, path = route.split(" ", 2)
      entry = registry_entry || {}
      params = (entry[:body] || {}).deep_dup.deep_merge((options["params"] || {}).deep_symbolize_keys.transform_values { |v| resolve(v) })
      (options["use"] || {}).each { |name, spec| path = path.sub(/:#{name}\b/, resolve(spec).to_s) }
      (entry[:path_params] || {}).each do |name, chain|
        record = ctx[:records].fetch(entry[:model].constantize).acme
        path = path.sub(":#{name}", chain.split(".").reduce(record) { |r, m| r.public_send(m) }.to_s)
      end
      path = path.sub(/:id\b/, acme_value(entry).to_s) if path.match?(/:id\b/)
      path = path.sub(":data_type", ctx[:records].fetch(RetentionRule).acme.data_type) if path.include?(":data_type")
      if entry[:globex_param]
        *parents, leaf = entry[:globex_param].to_s.split(".").map(&:to_sym)
        parents.reduce(params) { |hash, key| hash[key] ||= {} }[leaf] = acme_value(entry)
      end
      [ verb.downcase.to_sym, path, params ]
    end

    # Appel isolé : point de sauvegarde annulé, compteurs de débit remis à zéro (des centaines d'appels par compte).
    def call(route, registry_entry, options)
      verb, path, params = request_for(route, registry_entry, options)
      Rack::Attack.cache.store.clear
      ActiveRecord::Base.transaction(requires_new: true) do
        accept = if options["format"] == "html" then "text/html"
        elsif path.end_with?("/paper", "/pdf") then "application/pdf"
        else "application/json"
        end
        process(verb, path, params: params, headers: { "Accept" => accept })
        raise ActiveRecord::Rollback
      end
      response
    end

    # Une entrée de la liste suffit ; une entrée qui est elle-même une liste exige toutes ses permissions.
    def allowed?(options, perms)
      required = Array(options["perm"])
      required == [ "session" ] || required.any? { |p| (Array(p) - perms).empty? }
    end

    def denied?(response)
      denied_statuses.include?(response.status) || (response.status == 302 && response.location.to_s.include?("/app/session"))
    end

    def prepare!
      map_groups!(acme)
      acme_kiosk
      # Phrase Wi-Fi en attente sur le site d'Acme : son activation est appelée (et annulée) sous chaque compte.
      with_tenant(acme) { ctx[:sites][acme].site_tenant_for(acme).generate_wifi_passphrase! }
      # Présence des employés (OPT-02) activée pour l'entité (V2-1, paramètre d'entité) et sur le site d'Acme : pointer y
      # répond 200 et non 404.
      acme.update!(employee_presence_enabled: true)
      with_tenant(acme) { ctx[:sites][acme].site_tenant_for(acme).update_settings!(employee_presence: true) }
      # Fichiers présents : sans eux, l'ouverture rendrait 404 comme un refus et la matrice ne prouverait rien.
      pdf = -> { { io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: "fichier.pdf", content_type: "application/pdf" } }
      with_tenant(acme) do
        ctx[:sites][acme].access_plan.attach(**pdf.call)
        ctx[:sites][acme].site_tenant_for(acme).logo.attach(io: StringIO.new(fake_png), filename: "logo.png", content_type: "image/png")
        ctx[:records].fetch(Policy).acme.document.attach(**pdf.call)
        ctx[:records].fetch(VisitorDocument).acme.file.attach(**pdf.call)
        parcel = ctx[:records].fetch(Parcel).acme
        parcel.label_photo.attach(io: StringIO.new(fake_jpeg), filename: "etiquette.jpg", content_type: "image/jpeg")
        parcel.signature.attach(io: StringIO.new(fake_png), filename: "signature.png", content_type: "image/png")
      end
    end

    # QR personnel du compte (OPT-02) : sa lecture répond 200 et non 404.
    def issue_qr!(user)
      with_tenant(acme) { EmployeeQrCode.issue!(user) }
    end

    # Toutes les routes de la matrice sous la session courante ; perms = permissions effectives attendues du compte.
    def sweep(label, perms, observed: nil, used_ok: nil)
      matrix_routes.filter_map do |route, options|
        next if route == "DELETE /app/session" || options["perm"] == "public"

        allowed = allowed?(options, perms)
        res = call(route, matrix_registry[route], options)
        observed[route][label] = res.status if observed
        ok = if allowed
          used_ok[route] << res.status if used_ok && Array(options["ok"]).include?(res.status)
          (!denied?(res) && res.status != 401) || Array(options["ok"]).include?(res.status)
        else
          denied?(res)
        end
        "#{label} #{route} → #{res.status} (attendu : #{allowed ? 'ouvert' : 'refusé'})" unless ok
      end
    end

    it "ouvre chaque route aux seuls rôles qui en détiennent la permission" do
      prepare!
      observed = Hash.new { |h, k| h[k] = {} }
      used_ok = Hash.new { |h, k| h[k] = [] }
      failures = roles.flat_map do |role, account|
        issue_qr!(sign_in(account["login"]))
        sweep(role, account["roles"].flat_map { |key| Seuil::Permissions::BUILT_IN_ROLES.fetch(key) }.uniq, observed: observed, used_ok: used_ok)
          .tap { delete "/app/session" }
      end
      # Un statut admis en plus doit servir : la matrice ne garde pas d'exception morte qui masquerait un refus futur.
      routes.each { |route, options| (Array(options["ok"]) - used_ok[route]).each { |st| failures << "#{route} : ok #{st} jamais observé" } }
      expect(failures).to eq([]), "\n#{failures.join("\n")}"
      doc = Rails.root.join("docs/securite/matrice-routes.md")
      if ENV["SEUIL_MATRIX_DOC"] == "1"
        File.write(doc, matrix_doc(roles, routes, observed))
      else
        expect(File.read(doc)).to eq(matrix_doc(roles, routes, observed)), "docs/securite/matrice-routes.md périmé : SEUIL_MATRIX_DOC=1 bin/rspec #{__FILE__}"
      end
    end

    # L'administrateur détient presque tout : sous les seuls rôles intégrés, échanger deux permissions qu'il est seul à
    # avoir (roles.manage ↔ settings.manage) passerait inaperçu. Ici, l'hôte reçoit tour à tour un rôle personnalisé
    # d'UNE permission : chaque permission ouvre exactement les routes que la matrice lui attribue, et rien d'autre.
    it "ouvre à chaque permission seule (rôle personnalisé ajouté à un hôte) exactement ses routes" do
      prepare!
      host = roles.fetch("host")
      base = host["roles"].flat_map { |key| Seuil::Permissions::BUILT_IN_ROLES.fetch(key) }.uniq
      user = sign_in(host["login"])
      issue_qr!(user)
      failures = (Seuil::Permissions::ALL - base).flat_map do |permission|
        with_tenant(acme) do
          RoleAssignment.where(user: user, source: "manual").delete_all
          role = Role.create!(tenant: acme, key: "seule_#{permission.tr('.', '_')}", name_i18n: { "fr" => permission }, permissions: [ permission ])
          RoleAssignment.create!(user: user, role: role, source: "manual")
        end
        sweep("hôte + #{permission}", base + [ permission ])
      end
      expect(failures).to eq([]), "\n#{failures.join("\n")}"
    end

    def matrix_doc(roles, routes, observed)
      lines = routes.map do |route, options|
        required = Array(options["perm"]).map { |p| Array(p).join(" et ") }
        cells = roles.keys.map do |role|
          next "—" unless observed[route].key?(role)

          allowed = allowed?(options, roles[role]["roles"].flat_map { |key| Seuil::Permissions::BUILT_IN_ROLES.fetch(key) })
          "#{allowed ? 'ouvert' : 'refusé'} (#{observed[route][role]})"
        end
        "| `#{route}` | #{required.join(' ou ')} | #{cells.join(' | ')} |"
      end
      <<~MD
        # Matrice des routes du back-office : rôle × attendu (SECU-10)

        Tirée de `spec/security/route_matrix.yml` par `spec/security/route_matrix_spec.rb` (`SEUIL_MATRIX_DOC=1`).
        Attendu déduit des permissions des rôles intégrés (`lib/seuil/permissions.rb`) ; entre parenthèses, le statut
        HTTP observé sur un enregistrement de l'entité de l'appelant. « refusé » = 403, ou 404 quand la ressource est
        hors de la portée du rôle (on ne dit pas qu'elle existe). Comptes : #{roles.map { |r, a| "#{r} = `#{a['login']}` (#{a['roles'].join(' + ')})" }.join(' ; ')}.
        Sans session, toute route du back-office renvoie à la connexion (302) ; voir aussi la section des autres espaces.
        Les routes `public` (connexion, service worker) et la déconnexion ne figurent pas dans la boucle des rôles.
        Chaque permission est en outre éprouvée seule (rôle personnalisé d'une permission ajouté à un hôte) : elle ouvre
        exactement les routes qui la citent. Contrôle de fraîcheur dans `bin/ci` : ce fichier doit être celui que la spec
        produit.

        | Route | Permission (une suffit ; « et » : toutes) | #{roles.keys.join(' | ')} |
        |---|---|#{roles.keys.map { '---' }.join('|')}|
        #{lines.join("\n")}

        ## Autres espaces, sans session ni jeton

        | Espace | Sans authentification | Authentification attendue |
        |---|---|---|
        | `/api/v1/*` | 401 | jeton Bearer de l'entité (portée `read`) |
        | `/kiosk/*` (hors activation, service worker) | 401 | cookie d'appareil `seuil_kiosk_device` (code d'activation) |
        | `/visit/:token` | 410 (jeton inconnu ou falsifié : même réponse qu'un lien expiré) | lien signé émis pour la visite |
        | `/visit/privacy/:id` | 404 (entité inconnue ou inactive) ; 200 pour une entité active | aucune : texte de confidentialité public (RGPD-03) |
        | `/up/jobs` | 401 (404 si `SEUIL_OPS_TOKEN` absent) | `Authorization: Bearer <SEUIL_OPS_TOKEN>` |
      MD
    end
  end

  describe "appels sans aucune authentification" do
    let(:acme) { create(:tenant, :acme) }

    def fill(path) = path.gsub(/:[a-z_]+/) { SecureRandom.uuid }

    it "renvoie chaque route du back-office à la connexion, et refuse l'API, le kiosque et le lien visiteur" do
      failures = []
      self.class.app_routes.each do |route|
        verb, path = route.split(" ", 2)
        options = routes[route] || {}
        next if path.start_with?("/app") && options["perm"] == "public"
        next if [ "GET /kiosk/activate", "POST /kiosk/activate", "GET /kiosk/service-worker" ].include?(route)

        Rack::Attack.cache.store.clear
        process(verb.downcase.to_sym, fill(path), headers: { "Accept" => "application/json" })
        status = response.status
        ok = case path
        when %r{\A/app} then status == 302 && response.location.to_s.include?("/app/session/new")
        when %r{\A/api/v1} then status == 401
        when %r{\A/kiosk} then [ 401, 404 ].include?(status)
        # Page publique de confidentialité (RGPD-03) : sans jeton par nature ; entité inconnue → 404 qui ne dit rien.
        when %r{\A/visit/privacy/} then status == 404
        when %r{\A/visit} then status == 410 # lien inconnu ou falsifié : même page que « lien expiré », sans oracle
        end
        failures << "#{route} → #{status}" unless ok
      end
      expect(failures).to eq([]), "\n#{failures.join("\n")}"
    end

    it "garde /up/jobs fermé sans le jeton d'exploitation et l'ouvre avec lui" do
      previous = ENV.fetch("SEUIL_OPS_TOKEN", nil)
      ENV["SEUIL_OPS_TOKEN"] = "jeton-de-recette-#{SecureRandom.hex(8)}"
      begin
        get "/up/jobs"
        expect(response).to have_http_status(:unauthorized)
        get "/up/jobs", headers: { "Authorization" => "Bearer faux" }
        expect(response).to have_http_status(:unauthorized)
        get "/up/jobs", headers: { "Authorization" => "Bearer #{ENV.fetch('SEUIL_OPS_TOKEN')}" }
        expect(response.status).to be_in([ 200, 503 ])
        expect(response.body).not_to match(/acme|globex/i)
      ensure
        ENV["SEUIL_OPS_TOKEN"] = previous
      end
    end
  end
end
