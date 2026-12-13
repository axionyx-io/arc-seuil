# frozen_string_literal: true

require "rails_helper"
require "open3"
require "yaml"

# Exigences couvertes : V2-21, V2-22, SECU-05, DISP-05. Sauvegarde et restauration d'une installation par l'assistant
# sur base EXTERNE (essai d'installation en conteneurs du 10/12, Axionyx 13h08, revue de code 12h09) : bin/community-backup et bin/community-restore
# passent au client du conteneur mysql les options TLS tirées de DB_SSL_MODE et DB_SSL_CA, lus comme DONNÉES
# (seuil_db_tls_args, lib/seuil/backup_common.sh) : seules les valeurs de bin/seuil-config sont admises, toute autre
# est refusée avant la moindre connexion, et rien de la valeur n'est jamais exécuté.
RSpec.describe "seuil_db_tls_args : TLS du client de sauvegarde vers une base externe", type: :task do
  let(:dir) { Pathname(Dir.mktmpdir("db-tls-args")) }
  let(:witness) { dir.join("x") }

  after { FileUtils.rm_rf(dir) }

  # Les valeurs arrivent comme ARGUMENTS (données), exactement comme le font les deux scripts après lecture par sed.
  def tls_args(mode, ca)
    out, err, status = Open3.capture3("bash", "-c", 'source "$0"; seuil_db_tls_args "$1" "$2"',
                                      Rails.root.join("lib/seuil/backup_common.sh").to_s, mode, ca)
    [ status.success?, out.lines.map(&:chomp), err ]
  end

  it "valeurs de bin/seuil-config : options attendues ; Vérifier sans fichier = magasin du système de l'image mysql" do
    expect(tls_args("", "")).to eq([ true, [], "" ])
    expect(tls_args("required", "")).to eq([ true, [ "--ssl-mode=REQUIRED" ], "" ])
    expect(tls_args("verify_identity", "/run/seuil/db-ca.pem"))
      .to eq([ true, [ "--ssl-mode=VERIFY_IDENTITY", "--ssl-ca=/run/seuil/db-ca.pem" ], "" ])
    expect(tls_args("verify_identity", ""))
      .to eq([ true, [ "--ssl-mode=VERIFY_IDENTITY", "--ssl-ca=/etc/pki/tls/certs/ca-bundle.crt" ], "" ])
  end

  it "le CA n'est lu que par verify_identity : ailleurs le chemin fixe est IGNORÉ, comme à l'exécution" do
    expect(tls_args("required", "/run/seuil/db-ca.pem")).to eq([ true, [ "--ssl-mode=REQUIRED" ], "" ])
    expect(tls_args("", "/run/seuil/db-ca.pem")).to eq([ true, [], "" ])
  end

  it "toute autre valeur est REFUSÉE (un CA étrange aussi sous required et sans mode), sans rien imprimer sur la sortie" do
    [ [ "preferred", "" ], [ "REQUIRED", "" ], [ "verify_ca", "" ], [ "disabled", "" ], [ " required", "" ],
      [ "verify_identity", "/etc/ssl/ca.pem" ], [ "verify_identity", "/run/seuil/db-ca.pem " ],
      [ "required", "/etc/ssl/ca.pem" ], [ "", "/etc/ssl/ca.pem" ], [ "", "/run/seuil/db-ca.pem/" ] ].each do |mode, ca|
      ok, out, err = tls_args(mode, ca)
      expect([ mode, ca, ok, out ]).to eq([ mode, ca, false, [] ])
      expect(err).to include("refusé")
    end
  end

  it "valeur PIÉGÉE ($(…), `…`, ;…, saut de ligne) dans DB_SSL_MODE ou DB_SSL_CA : refusée, RIEN n'est exécuté" do
    traps = [ "$(touch #{witness})", "`touch #{witness}`", ";touch #{witness}", "required;touch #{witness}",
              "required\ntouch #{witness}", "required$(touch #{witness})", "verify_identity`touch #{witness}`" ]
    traps.each do |trap|
      expect(tls_args(trap, "").first).to be(false)
      expect(tls_args("verify_identity", trap).first).to be(false)
      expect(tls_args("", trap).first).to be(false)
    end
    expect(witness).not_to exist
  end

  # Restauration : 2 clients reçoivent les options (contrôle préalable de la base externe, lot du 11/12 item 15, puis
  # mysql_admin) ; calculées avant le premier.
  it "restauration : options TLS calculées avant le contrôle préalable de la base externe" do
    restore = Rails.root.join("bin/community-restore").read
    expect(restore.index("tls=$(seuil_db_tls_args")).to be < restore.index("preflight_sql()")
  end

  it "les deux scripts calculent les options AVANT toute connexion et les passent au client ; mysql monte la CA" do
    backup = Rails.root.join("bin/community-backup").read
    restore = Rails.root.join("bin/community-restore").read
    # 3e argument (lot du 11/12, item 8) : magasin du système de l'image qui lance le client (mysql ou migrate).
    expect(backup).to include('tls=$(seuil_db_tls_args "$(config_get DB_SSL_MODE)" "$(config_get DB_SSL_CA)" "$SEUIL_DB_SYSTEM_CA") || exit 1')
    expect(restore).to include('tls=$(seuil_db_tls_args "$(env_get DB_SSL_MODE)" "$(env_get DB_SSL_CA)" "$SEUIL_DB_SYSTEM_CA" 2>&1) || fail "$tls"')
    { backup => 1, restore => 2 }.each do |script, clients|
      expect(script.index("tls=$(seuil_db_tls_args")).to be < script.index("mysql_admin()")
      expect(script.scan('${tls_args[@]+"${tls_args[@]}"}').size).to eq(clients)
      expect(script).not_to match(/\$\{?DB_SSL_(MODE|CA)/)
    end
    # Restauration : options calculées avant la moindre écriture (modified=1) et avant le contrôle de la pile.
    expect(restore.index("tls=$(seuil_db_tls_args")).to be < restore.index("modified=1")
    expect(restore.index("tls=$(seuil_db_tls_args")).to be < restore.index('echo "== Pile cible"')
    mysql = YAML.safe_load(Rails.root.join("compose.community.yaml").read, aliases: true).dig("services", "mysql", "volumes")
    expect(mysql).to include("${SEUIL_DB_CA_FILE:-/dev/null}:/run/seuil/db-ca.pem:ro")
  end
end
