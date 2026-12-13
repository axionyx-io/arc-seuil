# frozen_string_literal: true

require "rails_helper"
require "open3"
require "tmpdir"
require Rails.root.join("lib/seuil/installer/config_keys").to_s
require Rails.root.join("lib/seuil/installer/config_store").to_s

# Exigences couvertes : V2-21, V2-22 (régler un connecteur après l'installation par l'assistant, sans éditeur dans
# l'image ; arbitrage Axionyx du 09/12 19:39Z : liste fermée, écriture atomique 0600, aucune valeur affichée).
RSpec.describe "bin/seuil-config : réglages de /config/seuil.env", type: :task do
  let(:root) { Dir.mktmpdir }
  let(:env) { { "SEUIL_CONFIG_DIR" => File.join(root, "config"), "SEUIL_MIGRATION_DIR" => File.join(root, "migration") } }
  let(:store) { Seuil::Installer::ConfigStore.new(env["SEUIL_CONFIG_DIR"], migration_dir: env["SEUIL_MIGRATION_DIR"]) }
  let(:keys) { Seuil::Installer::ConfigKeys }

  before { store.generate! }
  after { FileUtils.remove_entry(root) }

  def run(*args, stdin: "")
    out, err, status = Open3.capture3(env, "ruby", Rails.root.join("bin/seuil-config").to_s, *args, stdin_data: stdin)
    [ status.exitstatus, out + err ]
  end

  it "règle plusieurs clés d'un coup, et un secret lu sur l'entrée, en 0600, sans jamais afficher une valeur" do
    code, out = run("set", "SEUIL_DIRECTORY_ADAPTER=ldap", "LDAP_HOST=ldap.exemple.ch")
    expect([ code, out ]).to match([ 0, /SEUIL_DIRECTORY_ADAPTER, LDAP_HOST.*restart web jobs/m ])
    expect(run("set", "LDAP_BIND_PASSWORD", stdin: "s3cret 'avec' apostrophes\n").first).to eq(0)
    expect(store.app_values).to include("SEUIL_DIRECTORY_ADAPTER" => "ldap", "LDAP_HOST" => "ldap.exemple.ch",
                                        "LDAP_BIND_PASSWORD" => "s3cret 'avec' apostrophes")
    expect(File.stat(store.env_path).mode & 0o777).to eq(0o600)
    expect(Dir.children(store.dir).grep(/tmp/)).to eq([]) # fichier temporaire renommé, jamais laissé
  end

  # Installation : une réécriture par fichier temporaire + rename prend le mode du temporaire
  # (0600), jamais celui de l'ancien fichier, même élargi à la main.
  it "réécrit seuil.env en 0600 même si l'ancien fichier avait été ouvert à 0644" do
    File.chmod(0o644, store.env_path)
    expect(run("set", "LDAP_HOST=ldap.exemple.ch").first).to eq(0)
    expect(File.stat(store.env_path).mode & 0o777).to eq(0o600)
    File.chmod(0o644, store.env_path)
    expect(run("unset", "LDAP_HOST").first).to eq(0)
    expect(File.stat(store.env_path).mode & 0o777).to eq(0o600)
  end

  # G5 FINAL M2 (revue de code 10h43, Axionyx 11h43-11h44) : chiffrement vers la base externe ; valeurs contrôlées À « set »
  # (jamais un arrêt au démarrage de web), vide refusé (une valeur vidée ne coupe jamais le chiffrement), unset permis.
  it "DB_SSL_MODE et DB_SSL_CA : vide → « utilisez unset » ; valeur non admise refusée, jamais répétée ; rien d'écrit" do
    before = File.read(store.env_path)
    { "DB_SSL_MODE=" => /valeur vide : pour retirer la clé, utilisez unset \(DB_SSL_MODE\)/,
      "DB_SSL_MODE=requierd" => /valeur refusée : DB_SSL_MODE : required ou verify_identity/,
      "DB_SSL_MODE=disabled" => /required ou verify_identity/, "DB_SSL_MODE=Required" => /required ou verify_identity/,
      "DB_SSL_CA=" => /utilisez unset \(DB_SSL_CA\)/, "DB_SSL_CA=/etc/ssl/certs/ca.pem" => %r{seulement /run/seuil/db-ca.pem},
      "DB_SSL_CA=/run/seuil/db-ca.pem\u0020" => %r{seulement /run/seuil/db-ca.pem} }.each do |arg, message|
      code, out = run("set", "LDAP_HOST=ok", arg)
      expect([ code, out ]).to match([ 1, message ]), arg
      expect(out).not_to include("requierd") # la valeur n'est jamais répétée
    end
    expect(run("set", "DB_SSL_MODE", stdin: "\n")).to match([ 1, /utilisez unset/ ]) # Entrée seule sur l'entrée standard
    expect(File.read(store.env_path)).to eq(before) # rien d'écrit, pas même LDAP_HOST
  end

  it "DB_SSL_MODE et DB_SSL_CA : valeurs admises écrites, puis retirées par unset" do
    expect(run("set", "DB_SSL_MODE=verify_identity", "DB_SSL_CA=/run/seuil/db-ca.pem").first).to eq(0)
    expect(store.app_values).to include("DB_SSL_MODE" => "verify_identity", "DB_SSL_CA" => "/run/seuil/db-ca.pem")
    expect(run("set", "DB_SSL_MODE=required").first).to eq(0)
    expect(run("unset", "DB_SSL_MODE", "DB_SSL_CA").first).to eq(0)
    expect(store.app_values.keys.grep(/DB_SSL/)).to eq([])
  end

  it "liste les clés présentes, valeurs masquées ; retire une clé" do
    run("set", "LDAP_BIND_PASSWORD", stdin: "s3cret-visible")
    code, out = run("list")
    expect([ code, out ]).to match([ 0, include("LDAP_BIND_PASSWORD=********", "SECRET_KEY_BASE=********") ])
    expect(store.app_values.values.any? { |value| value.length > 8 && out.include?(value) }).to be(false)
    expect(run("unset", "LDAP_BIND_PASSWORD").first).to eq(0)
    expect(store.app_values).not_to have_key("LDAP_BIND_PASSWORD")
  end

  it "refuse clé inconnue, secret généré, compte MySQL, compte de migration et valeur sur plusieurs lignes, sans rien écrire" do
    before = File.read(store.env_path)
    { "INCONNUE=1" => /clé inconnue/, "SECRET_KEY_BASE=x" => /géré par l'installation/,
      "SEUIL_DATABASE_PASSWORD=x" => /géré par l'installation/, "SEUIL_DATABASE_ADMIN_PASSWORD=x" => /ADR-0006/,
      "MYSQL_ROOT_PASSWORD=x" => /ADR-0006/, "bad-name=1" => /clé inconnue, voir bin\/seuil-config list/ }.each do |arg, message|
      expect(run("set", "LDAP_HOST=ok", arg)).to match([ 1, message ]), arg
    end
    expect(run("set", "SMTP_HOST", stdin: "a\nb\nc")).to match([ 1, /valeur refusée/ ])
    expect(File.read(store.env_path)).to eq(before)
  end

  # Revue de code i-m11 : un secret en argument finirait dans l'historique et dans ps.
  it "refuse un secret passé en argument, avec la forme par l'entrée standard, sans rien écrire" do
    before = File.read(store.env_path)
    %w[SMTP_PASSWORD LDAP_BIND_PASSWORD EXOS_API_KEY M365_CLIENT_SECRET SMS_GATEWAY_TOKEN SEUIL_S3_SECRET_ACCESS_KEY
       TEAMS_WORKFLOW_URL SEUIL_INTRANET_WEBHOOK_URL].each do |key|
      code, out = run("set", "LDAP_HOST=ok", "#{key}=valeur-secrete")
      expect([ code, out ]).to match([ 1, /#{key} est un secret : passez la valeur par l'entrée standard.*set #{key} < fichier/m ]), key
      expect(out).not_to include("valeur-secrete")
    end
    expect(File.read(store.env_path)).to eq(before)
  end

  it "classe chaque clé connue : secret par son nom, ou adresse avec une décision explicite" do
    expect(keys::SECRET).to include("SMTP_PASSWORD", "LDAP_BIND_PASSWORD", "EXOS_PASSWORD", "UNIFI_API_KEY")
    expect(keys::SECRET).not_to include("LDAP_HOST", "SEUIL_BACKUP_SIGNING_KEY", "SEUIL_S3_ACCESS_KEY_ID", "EXOS_BASE_URL")
    # i-m12 (Axionyx 19:52Z puis 19:53Z) : toute clé qui désigne une adresse a une décision EXPLICITE.
    addresses = keys::KNOWN.grep(/URL|ADDRESS|DSN/)
    expect(addresses - keys::SECRET_ADDRESSES - keys::NOT_SECRET).to eq([])
    expect(keys::SECRET_ADDRESSES & keys::NOT_SECRET).to eq([])
    expect(keys::SECRET_ADDRESSES + keys::NOT_SECRET - keys::KNOWN).to eq([])
    expect(keys::SECRET).to include(*keys::SECRET_ADDRESSES)
  end

  # Revue de code i-m13 : un secret tapé seul (sans « = ») n'est jamais répété ; un nom en forme de clé l'est, tronqué à 16.
  # i-m15 : une clé inconnue n'est jamais répétée, même tronquée.
  it "ne répète jamais une clé inconnue, même en forme de clé (un secret tapé seul en majuscules)" do
    %w[motdepasse-Secret!42 A1B2C3D4E5F6A7B8C9D0 ABCDEFGHIJKLMNOPQRSTUVWXYZ=1].each do |arg|
      code, out = run("set", arg)
      expect([ code, out ]).to match([ 1, /clé inconnue, voir bin\/seuil-config list/ ]), arg
      expect(out).not_to include(arg[0, 4])
    end
  end

  # i-m14 : une valeur vide n'efface jamais un secret en silence.
  it "refuse une valeur vide pour un secret (Entrée seule, fichier vide), sans rien écrire" do
    run("set", "LDAP_BIND_PASSWORD", stdin: "ancien-secret")
    before = File.read(store.env_path)
    [ "", "\n" ].each do |input|
      expect(run("set", "LDAP_BIND_PASSWORD", stdin: input)).to match([ 1, /valeur vide : pour retirer la clé, utilisez unset/ ])
    end
    expect(File.read(store.env_path)).to eq(before)
    expect(run("set", "LDAP_HOST=").first).to eq(0) # clé ordinaire : vide permis
  end

  # Axionyx 19:52Z : sur un terminal (run SANS -T), la valeur d'un secret est saisie masquée, jamais affichée.
  it "saisit un secret masqué sur un terminal, sans l'afficher ni le mettre en argument" do
    require "pty"
    output = +""
    status = nil
    PTY.spawn(env, "ruby", Rails.root.join("bin/seuil-config").to_s, "set", "LDAP_BIND_PASSWORD") do |reader, writer, pid|
      buffer = String.new(encoding: Encoding::BINARY) # readpartial rend du BINARY
      buffer << reader.readpartial(256) until buffer.include?("saisie masquée".b)
      writer.write("s3cret-tape\r")
      begin
        loop { buffer << reader.readpartial(256) }
      rescue EOFError, Errno::EIO
        nil
      end
      _, status = Process.wait2(pid)
      output = buffer.force_encoding(Encoding::UTF_8)
    end
    expect([ status.exitstatus, output.include?("LDAP_BIND_PASSWORD (saisie masquée)"), output.include?("s3cret-tape") ]).to eq([ 0, true, false ])
    expect(store.app_values["LDAP_BIND_PASSWORD"]).to eq("s3cret-tape")
  end

  it "liste fermée : chaque clé est lue par le code, et couvre .env.production.example hors clés gérées" do
    code = Dir[Rails.root.join("{app,config,lib}/**/*.{rb,yml,erb}")].sum("") { |path| File.read(path) }
    read = code.scan(/ENV(?:\.fetch\(|\[)"([A-Z][A-Z0-9_]+)"/).flatten.to_set + code.scan(/ENV\.fetch\("([A-Z0-9_]+)"/).flatten
    scripts = Dir[Rails.root.join("bin/*")].select { |path| File.file?(path) }.sum("") { |path| File.read(path) } # sauvegarde
    expect(keys::KNOWN.reject { |key| read.include?(key) || scripts.match?(/\b#{key}\b/) }).to eq([])
    example = File.read(Rails.root.join(".env.production.example")).scan(/^([A-Z][A-Z0-9_]+)=/).flatten
    expect(example - keys::KNOWN - keys::MANAGED - keys::MIGRATION).to eq([])
    expect(keys::KNOWN & (keys::MANAGED + keys::MIGRATION)).to eq([])
  end
end
