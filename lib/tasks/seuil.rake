# frozen_string_literal: true

# Tâches d'exploitation d'Arc Seuil. Les tâches lourdes (purges, synchronisation) arrivent aux lots suivants.
namespace :seuil do
  # Diagramme entité-relation des seuls modèles métier (hors Solid*, Active Storage), CDC §9.
  def seuil_erd_write(basename)
    require "rails_erd/diagram/mermaid"
    Rails.application.eager_load!
    models = ApplicationRecord.descendants.reject(&:abstract_class?).sort_by(&:name)
    if models.empty?
      File.write("#{basename}.mmd", "erDiagram\n  %% aucun modèle métier défini\n")
      return "#{basename}.mmd"
    end
    domain = RailsERD::Domain.new(models, warn: false)
    RailsERD::Diagram::Mermaid.new(
      domain,
      filename: basename, title: "Arc Seuil — modèle de données",
      attributes: %i[content foreign_keys primary_keys], inheritance: true, direct: true, sort: true
    ).create
  end

  namespace :recette do
    desc "Lève le verrou de connexion (Rack::Attack) : seuil:recette:unlock[login,ip] ; sans argument, tous les compteurs"
    task :unlock, [ :login, :ip ] => :environment do |_t, args|
      # Outil de RECETTE seulement : refusé hors test et hors démonstration ; en
      # service, « Débloquer » de l'écran Rôles ou seuil:unlock (compte de secours), tous deux journalisés.
      unless Rails.env.test? || Seuil::Demo.enabled?
        abort "seuil:recette:unlock refusé : outil de recette, réservé aux tests et à l'instance de démonstration " \
              "(SEUIL_DEMO_MODE=1). En service : « Débloquer » dans l'écran Rôles, ou bin/rails \"seuil:unlock[login]\" " \
              "pour un compte local de secours."
      end
      # Codes faux PAR COMPTE et suspension de la double authentification (point 5, G3 d'Axionyx du 28/11) : levés aussi,
      # pour ce compte, ou pour tous sans argument. Chaque levée est journalisée comme seuil:unlock (acteur « console »,
      # sujet le compte, aucune donnée personnelle dans le détail) : jamais un verrou levé sans trace.
      accounts = User.where.not(locked_at: nil).or(User.where(failed_logins: 1..))
      accounts = accounts.where(login: args[:login].to_s.strip.downcase) if args[:login].present?
      lifted = accounts.to_a.each do |user|
        user.unlock!
        Seuil::Audit.record(user.local? ? "rescue_account.unlocked" : "two_factor.unlocked", actor: "console", tenant: nil,
                                                                                            subject: user, after: { "by" => "console" })
      end.size
      puts "codes faux et suspensions levés : #{lifted} compte(s)"
      # Effacement des COMPTEURS de limite (écart fermé avant fusion, Axionyx 28/11 23h10) : journalisé rate_limit.reset,
      # acteur « console », au journal commun et, pour un compte connu, au journal de ses entités (MEMBER_ACCOUNT_ACTIONS).
      # Même règle que les lignes de connexion (identifiant et adresse en clair dans le journal, jamais de secret) : sujet
      # le compte s'il existe, sinon l'identifiant saisi ; adresse visée en clair. Rien d'effacé : aucune ligne.
      login = args[:login].to_s.strip.downcase.presence
      ip = args[:ip].to_s.strip.presence
      if login || ip
        cleared = Rack::Attack.reset_login_counters!(login: login, ip: ip, include_ip: true)
        counters = login && ip ? "account_and_address" : (login ? "account" : "address")
        account = login && User.find_by(login: login)
        detail = { "counters" => counters, "cleared" => cleared }
        detail["login"] = login if login && account.nil?
        detail["address"] = ip if ip
        Seuil::Audit.record("rate_limit.reset", actor: "console", tenant: nil, subject: account.presence, after: detail) if cleared.positive?
        puts "compteurs remis à zéro pour #{[ login, ip ].compact.join(' / ')} (#{cleared} effacé(s))"
      else
        # Seuil::RateLimitStore#clear : DELETE des seules entrées de Rack::Attack (jamais un TRUNCATE, refusé au compte
        # applicatif) ; un magasin qui ne sait pas les compter (mémoire, tests) est vidé.
        store = Rack::Attack.cache.store
        deleted = store.clear
        unless deleted.is_a?(Integer) && deleted.zero?
          Seuil::Audit.record("rate_limit.reset", actor: "console", tenant: nil, after: { "counters" => "all", "cleared" => deleted })
        end
        puts "tous les compteurs Rack::Attack effacés (#{store.class.name}#{", #{deleted} entrées en base" if deleted.is_a?(Integer)})"
      end
    end
  end

  namespace :audit do
    desc "Vérifie la chaîne d'empreintes du journal d'audit (toutes les entités, ou seuil:audit:verify[slug])"
    task :verify, [ :slug ] => :environment do |_t, args|
      tenants = args[:slug] ? [ Tenant.find_by!(slug: args[:slug]) ] : Tenant.order(:slug).to_a
      failed = false
      ([ nil ] + tenants).each do |tenant|
        result = Seuil::Audit.verify(tenant)
        label = tenant ? tenant.slug : "(global)"
        state, detail =
          if result[:broken_at]
            [ "ROMPU", " — rupture à l'événement ##{result[:broken_at]}" ]
          elsif result[:truncated]
            [ "TRONQUÉ", " — l'ancre attend #{result[:anchored]} événements, la table en contient #{result[:count]}" ]
          else
            [ "OK", " (ancre : #{result[:anchored]})" ]
          end
        puts format("%-20s %-8s %6d événements%s", label, state, result[:count], detail)
        failed ||= !result[:ok]
      end
      abort "Journal d'audit altéré" if failed
    end
  end

  desc "Fumée de l'environnement courant (hors test) : Solid Cache/Queue/Cable sur leurs schémas, Rails.cache, POST /app/session sans 500"
  task smoke: :environment do
    abort "seuil:smoke se lance hors test (RAILS_ENV=development bin/rails seuil:smoke)" if Rails.env.test?
    checks = []
    begin
      Rails.cache.write("seuil:smoke", "ok", expires_in: 1.minute)
      checks << [ "Rails.cache (#{Rails.cache.class.name}) écrit et relit", Rails.cache.read("seuil:smoke") == "ok" ]
    rescue StandardError => e
      checks << [ "Rails.cache : #{e.class} #{e.message.truncate(120)}", false ]
    end
    begin
      AuditEvent.connection.execute("TRUNCATE TABLE audit_anchors")
      checks << [ "compte applicatif : TRUNCATE accepté (droits DDL à retirer, ADR-0006)", false ]
    rescue ActiveRecord::StatementInvalid => e
      checks << [ "compte applicatif sans droit DDL (TRUNCATE refusé)", e.message.include?("denied") ]
    end
    { "Solid Cache" => [ SolidCache::Entry, "_cache" ], "Solid Queue" => [ SolidQueue::Job, "_queue" ],
      "Solid Cable" => [ SolidCable::Message, "_cable" ] }.each do |name, (model, suffix)|
      db = model.connection.current_database
      checks << [ "#{name} sur le schéma #{db}", db.end_with?(suffix) && model.table_exists? ]
    rescue StandardError => e
      checks << [ "#{name} : #{e.class} #{e.message.truncate(120)}", false ]
    end
    env = Rack::MockRequest.env_for("/app/session", method: "POST", params: { login: "smoke", password: "x" },
                                    "HTTP_HOST" => "localhost", "REMOTE_ADDR" => "127.0.0.1")
    status, _headers, body = Rails.application.call(env)
    body.close if body.respond_to?(:close)
    checks << [ "POST /app/session répond #{status} (pas d'erreur serveur)", status < 500 ]
    checks.each { |label, ok| puts "#{ok ? '✔' : '✘'} #{label}" }
    abort "seuil:smoke : #{checks.count { |_, ok| !ok }} contrôle(s) en échec" unless checks.all?(&:last)
  end

  namespace :openapi do
    desc "Échoue si swagger/v1/openapi.yaml ne correspond plus aux request specs rswag (ADR-0020)"
    task check: :environment do
      path = Rails.root.join("swagger/v1/openapi.yaml")
      committed = File.exist?(path) ? File.read(path) : ""
      begin
        system("bin/rails rswag:specs:swaggerize >/dev/null 2>&1")
        current = File.read(path)
        if current.strip == committed.strip
          puts "swagger/v1/openapi.yaml est à jour"
        else
          File.write(path, committed)
          abort "swagger/v1/openapi.yaml est périmé : lancez bin/rails rswag:specs:swaggerize et commitez le fichier"
        end
      ensure
        File.write(path, committed) if committed.present? && File.read(path) != committed
      end
    end
  end

  desc "Génère le diagramme entité-relation docs/erd.mmd (Mermaid, rendu par GitHub) à partir des modèles"
  task erd: :environment do
    require "fileutils"
    FileUtils.mkdir_p("docs")
    seuil_erd_write("docs/erd")
    puts "docs/erd.mmd régénéré"
  end

  namespace :erd do
    desc "Échoue si docs/erd.mmd ne correspond plus aux modèles (CDC §9 : diagramme généré automatiquement)"
    task check: :environment do
      require "tmpdir"
      Dir.mktmpdir do |dir|
        current = File.read(seuil_erd_write("#{dir}/erd"))
        committed = File.exist?("docs/erd.mmd") ? File.read("docs/erd.mmd") : ""
        if current.strip == committed.strip
          puts "docs/erd.mmd est à jour"
        else
          abort "docs/erd.mmd est périmé : lancez bin/rails seuil:erd et commitez docs/erd.mmd"
        end
      end
    end
  end
end

# Le dump SQL doit être stable d'une machine à l'autre : on retire les compteurs AUTO_INCREMENT et la
# ligne « sandbox » propre au client MariaDB. Les triggers sont rechargés avec l'utilisateur qui charge le
# schéma (compte de migration, ADR-0006), sans DEFINER figé. Rails dumpe par base (db:schema:dump:<nom>) après
# une migration : on greffe le nettoyage sur chaque variante.
seuil_clean_structure_dumps = lambda do
  Dir[Rails.root.join("db/*structure.sql")].each do |path|
    sql = File.read(path)
    cleaned = sql.gsub(/ AUTO_INCREMENT=\d+/, "").gsub(%r{^/\*M!999999.*\n}, "")
    cleaned = cleaned.gsub(%r{/\*!50017 DEFINER=[^*]*\*/ ?}, "")
    File.write(path, cleaned) if cleaned != sql
  end
end
Rake::Task.tasks.map(&:name).grep(/\Adb:(schema:dump(:\w+)?|_dump)\z/).each do |task_name|
  Rake::Task[task_name].enhance { seuil_clean_structure_dumps.call }
end

namespace :seuil do
  desc "Crée (ou réinitialise) un compte local de secours avec TOTP : seuil:rescue_account[login,\"Nom\"]"
  task :rescue_account, [ :login, :name ] => :environment do |_t, args|
    login = args[:login].to_s.strip.downcase
    abort "usage : bin/rails \"seuil:rescue_account[admin.secours,Compte de secours]\"" if login.blank?

    password = SecureRandom.alphanumeric(20)
    user = User.find_or_initialize_by(login: login)
    user.assign_attributes(name: args[:name].presence || login, source: "local", ad_guid: nil, active: true, password: password)
    user.save!
    uri, codes = Authentication::Totp.enable!(user)
    Seuil::Audit.record("rescue_account.created", actor: "console", tenant: nil, subject: user)
    Seuil::Audit.record("rescue_account.otp_enabled", actor: "console", tenant: nil, subject: user)

    puts "Compte de secours #{login} prêt. Conservez ces informations hors ligne ; elles ne seront plus affichées."
    puts "  mot de passe        : #{password}"
    puts "  TOTP (otpauth URI)  : #{uri}"
    puts "  codes de secours    : #{codes.join(' ')}"
    puts "Attribuez-lui un rôle : RoleAssignment dans l'entité voulue (bin/rails console)."
  end

  # Recours du dernier administrateur (SECU-08) : son compte de secours verrouillé, personne ne peut le débloquer à
  # l'écran. Tracé dans le journal d'audit global (acteur « console ») ; docs/installation.md.
  desc "Débloque un compte local de secours verrouillé : seuil:unlock[login]"
  task :unlock, [ :login ] => :environment do |_t, args|
    login = args[:login].to_s.strip.downcase
    abort "usage : bin/rails \"seuil:unlock[admin.secours]\"" if login.blank?

    user = User.find_by(login: login, source: "local")
    abort "aucun compte local de secours « #{login} »" unless user
    abort "le compte « #{login} » n'est pas verrouillé" unless user.locked?

    user.unlock!
    Seuil::Audit.record("rescue_account.unlocked", actor: "console", tenant: nil, subject: user, after: { "by" => "console" })
    puts "Compte de secours #{login} débloqué (journal d'audit : rescue_account.unlocked, acteur console)."
  end
end

namespace :seuil do
  namespace :assets do
    desc "Échoue si le bundle initial du kiosque dépasse son budget (PERF-02 : 250 Ko gzip, plan du lot 1 §1.3)"
    task budget: :environment do
      require "zlib"
      budget_kb = Integer(ENV.fetch("SEUIL_KIOSK_BUDGET_KB", 250))
      abort "build Vite en échec" unless ViteRuby.commands.build
      root = ViteRuby.config.build_output_dir
      manifest = JSON.parse(root.join(".vite/manifest.json").read)
      collect = lambda do |key, seen|
        next seen if seen.include?(key)

        seen << key
        Array(manifest.dig(key, "imports")).each { |dep| collect.call(dep, seen) }
        seen
      end
      chunks = collect.call("entrypoints/kiosk.ts", [])
      files = chunks.flat_map { |key| [ manifest[key]["file"], *Array(manifest[key]["css"]) ] }.uniq
      gzip_kb = files.sum { |file| Zlib.gzip(root.join(file).binread, level: 9).bytesize } / 1024.0
      puts format("bundle initial du kiosque : %.1f Ko gzip (%d fichiers, budget %d Ko)", gzip_kb, files.size, budget_kb)
      abort "budget du kiosque dépassé" if gzip_kb > budget_kb
    end
  end
end

namespace :seuil do
  desc "Écrit le catalogue du journal d'audit (actions, types d'objet, champs et valeurs) pour la spec de l'écran Journal"
  task audit_catalog: :environment do
    File.write(Rails.root.join(Seuil::AuditCatalog::PATH), Seuil::AuditCatalog.json)
    puts Seuil::AuditCatalog::PATH
  end
end
