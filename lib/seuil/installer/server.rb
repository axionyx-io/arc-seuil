# frozen_string_literal: true

# Lance l'assistant d'installation (bin/seuil-boot installer, service installer de compose.community.yaml) : Puma, un
# seul processus, port SEUIL_INSTALLER_PORT (8080) du réseau interne, relayé par la porte de web (gate.rb). Affiche le
# jeton sur la sortie standard du conteneur, et nulle part ailleurs. Rend 0 dès que la porte de web ne le relaie plus
# (migrate fini et page des codes rendue), au plus tard DONE_TTL après l'installation, ou aussitôt si elle est déjà faite.
require "bundler/setup"
require "puma"
require "puma/server"
require_relative "app"

$stdout.sync = true
$stderr.sync = true
store = Seuil::Installer::ConfigStore.new(ENV.fetch("SEUIL_CONFIG_DIR", "/config"),
                                         migration_dir: ENV.fetch("SEUIL_MIGRATION_DIR", "/migration"))
# Installation faite : l'assistant ne sert plus. Redémarré pendant que les codes attendaient (installed récent, ni
# codes-shown ni codes-lost : handed_over? faux), ses secrets en mémoire sont perdus (jamais écrits sur disque) : il le
# note (codes-lost : la porte cède aussitôt, plus 15 min vers un lien mort) et le dit, puis sort. Installation plus
# ancienne, restaurée ou mise à jour (handed_over? vrai) : rien d'écrit, rien de dit (Axionyx 10/12 10h31-10h32).
LOST_LINE = "[installer] codes de l'administrateur non affichés, perdus au redémarrage de l'assistant : utilisez " \
            "seuil:rescue_account / Angaben des Administrators nicht angezeigt, beim Neustart verloren: " \
            "seuil:rescue_account verwenden / administrator details not shown, lost on restart: use seuil:rescue_account"
if store.installed?
  unless store.handed_over?
    begin
      store.mark_codes_lost!
    rescue SystemCallError => e
      warn "[installer] marqueur codes-lost non écrit : #{e.class} (la porte attendra DONE_TTL)"
    end
    puts LOST_LINE
  end
  puts "[installer] installation déjà faite : rien à faire"
  exit 0
end
abort "[installer] configuration absente : le service config doit tourner d'abord (compose.community.yaml)" unless store.configured?

port = Integer(ENV.fetch("SEUIL_INSTALLER_PORT", "8080"))
finished = Queue.new
app = Seuil::Installer::App.new(store: store)

banner = "JETON D'INSTALLATION / INSTALLATIONSTOKEN / INSTALLATION TOKEN"
line = "=" * 72
puts line, banner, "", "  #{app.token}", "",
     "Ouvrez http://localhost:#{ENV.fetch('SEUIL_PUBLIC_PORT', port)}/install et collez ce jeton.",
     "Nouveau jeton à chaque redémarrage du service installer (docker compose -f compose.community.yaml logs installer).", line

server = Puma::Server.new(app, nil, min_threads: 1, max_threads: 4, log_writer: Puma::LogWriter.null)
server.add_tcp_listener("0.0.0.0", port)
server.run
%w[TERM INT].each { |signal| trap(signal) { Thread.new { finished << false } } }
# Installation finie : l'assistant s'arrête quand la porte de web cède la place à Arc Seuil, c'est-à-dire migrate fini
# ET page des codes rendue une fois (codes-shown), ou au plus tard DONE_TTL après l'installation (même prédicat que la
# porte : ConfigStore#handed_over?) ; il ne garde pas le volume de migration monté pour rien. Les secrets de
# l'administrateur, en mémoire seulement, disparaissent avec lui (seuil:rescue_account).
Thread.new do
  loop do
    sleep 2
    if store.installed? && ((File.exist?(store.migrated_path) && store.handed_over?) ||
                            Time.now - File.mtime(store.marker_path) > Seuil::Installer::ConfigStore::DONE_TTL)
      finished << true
      break
    end
  end
end
ok = finished.pop
server.stop(true)
exit(ok ? 0 : 1)
