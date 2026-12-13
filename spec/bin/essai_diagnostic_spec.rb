# frozen_string_literal: true

require "rails_helper"
require "open3"
require Rails.root.join("lib/seuil/installer/config_store").to_s

# Exigences couvertes : V2-21, V2-22 (outillage de l'essai d'installation, lot du 11/12, item 2). Étape 5 de
# script/community/essai : quand le code N+1 n'est pas servi dans le délai, le diagnostic (dernier code, délai, état des
# services, fin des journaux) n'est imprimé que s'il ne contient aucune valeur secrète de seuil.env NI de migration.env
# ni le mot de passe de l'administrateur (script/community/diagnostic-sans-secret.sh) ; le délai se lit de
# SEUIL_ESSAI_N1_DELAI (360 s). revue de code 07:59 : la VRAIE répartition, générée par ConfigStore#generate! (MIGRATION_KEYS dans
# migration.env seulement), jamais un faux seuil.env qui porterait tout.
RSpec.describe "script/community/essai : diagnostic de l'étape 5 sans secret", type: :task do
  let(:dir) { Pathname(Dir.mktmpdir("essai-diag")) }
  let(:store) { Seuil::Installer::ConfigStore.new(dir.join("config").to_s, migration_dir: dir.join("migration").to_s) }
  let(:seuil_env) { dir.join("config/seuil.env") }
  let(:migration_env) { dir.join("migration/migration.env") }
  let(:app_values) { Seuil::EnvFile.read(seuil_env.to_s) }
  let(:migration_values) { Seuil::EnvFile.read(migration_env.to_s) }

  before do
    dir.join("config").mkpath
    dir.join("migration").mkpath
    store.generate!
  end

  after { FileUtils.remove_entry(dir) }

  def diagnose(text, envs: [ seuil_env, migration_env ], values: [])
    diag = dir.join("diag.txt").tap { |file| file.write(text) }
    Open3.capture2e("bash", "-c", '. "$0"; seuil_diag_sans_secret "$@"',
                    Rails.root.join("script/community/diagnostic-sans-secret.sh").to_s, diag.to_s, *envs.map(&:to_s), "--", *values)
  end

  it "répartition réelle : MIGRATION_KEYS dans migration.env seulement, secrets de l'application dans seuil.env" do
    keys = Seuil::Installer::ConfigStore::MIGRATION_KEYS
    expect(migration_values.keys).to match_array(keys)
    expect(app_values.keys & keys).to eq([])
    expect(app_values.keys).to include(*Seuil::Installer::ConfigStore::APP_SECRETS)
  end

  it "témoin : un diagnostic sans secret est imprimé tel quel (valeurs non secrètes comprises)" do
    text = "   compose ps : web Up\n   journal web : base #{app_values.fetch('SEUIL_DATABASE_NAME')} sur #{app_values.fetch('DB_HOST')}\n"
    expect(diagnose(text, values: [ "MotDePasseAdmin42" ]).then { |out, status| [ out, status.exitstatus ] }).to eq([ text, 0 ])
  end

  it "retient le diagnostic pour CHAQUE secret généré, de seuil.env comme de migration.env : seules les clés sont nommées" do
    Seuil::Installer::ConfigStore::GENERATED_SECRETS.each do |key|
      value = app_values[key] || migration_values.fetch(key)
      out, status = diagnose("journal migrate : erreur avec #{value} en clair\n")
      expect([ out, status.exitstatus ]).to eq([ "   diagnostic RETENU, non imprimé : il contient la valeur de #{key}\n", 1 ]), key
    end
  end

  it "revue de code 07:59 : sans migration.env, le mot de passe de migration n'aurait pas été vu ; fichier illisible ou vide = retenu" do
    leak = "journal migrate : #{migration_values.fetch('SEUIL_DATABASE_ADMIN_PASSWORD')}\n"
    expect(diagnose(leak, envs: [ seuil_env ]).first).to eq(leak) # le défaut de 455b5178, montré : imprimé en clair
    expect(diagnose(leak, envs: [ seuil_env, dir.join("absent.env") ]))
      .to match([ "   diagnostic RETENU, non imprimé : absent.env illisible, absence de secret non vérifiable\n", have_attributes(exitstatus: 1) ])
    dir.join("vide.env").write("")
    expect(diagnose("rien\n", envs: [ seuil_env, dir.join("vide.env") ]).first).to include("vide.env illisible")
  end

  it "apostrophes échappées de Seuil::EnvFile lues ; secret passé par l'essai (mot de passe de l'administrateur)" do
    seuil_env.write(seuil_env.read + "SMTP_PASSWORD='l'\\''admin-smtp'\n")
    expect(diagnose("erreur pour l'admin-smtp\n").first).to eq("   diagnostic RETENU, non imprimé : il contient la valeur de SMTP_PASSWORD\n")
    expect(diagnose("connexion de MotDePasseAdmin42\n", values: [ "MotDePasseAdmin42" ]).first)
      .to eq("   diagnostic RETENU, non imprimé : il contient la valeur de secret n°1 de l'essai\n")
  end

  it "l'essai : lit les DEUX fichiers ; délai lu de SEUIL_ESSAI_N1_DELAI (défaut 360 s), bornes, rappelé au diagnostic" do
    essai = Rails.root.join("script/community/essai").read
    expect(essai).to include("config cat /config/seuil.env >\"$work/seuil.env\" 2>/dev/null || : >\"$work/seuil.env\"")
    expect(essai).to include("config cat /migration/migration.env >\"$work/migration.env\" 2>/dev/null || : >\"$work/migration.env\"")
    expect(essai).to include('seuil_diag_sans_secret "$work/n1.diag" "$work/seuil.env" "$work/migration.env" -- "$password"')
    expect(essai).to include("n1_delay=${SEUIL_ESSAI_N1_DELAI:-360}", "for _ in $(seq 1 $(((n1_delay + 2) / 3))); do",
                             "N+1 non servi après ${n1_delay} s (SEUIL_ESSAI_N1_DELAI)")
    %w[0 abc 3601].each do |value|
      out, status = Open3.capture2e({ "SEUIL_ESSAI_N1_DELAI" => value }, "bash", "-c", <<~'BASH', Rails.root.join("script/community/essai").to_s)
        eval "$(sed -n '/^n1_delay=/,/exit 2; }$/p' "$0")"; echo accepte
      BASH
      expect([ out, status.exitstatus ]).to eq([ "SEUIL_ESSAI_N1_DELAI : entier de 3 à 3600 secondes attendu (reçu : #{value})\n", 2 ]), value
    end
  end
end
