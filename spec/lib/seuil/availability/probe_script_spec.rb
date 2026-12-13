# frozen_string_literal: true

require "rails_helper"
require "open3"
require "socket"

# Exigences couvertes : DISP-01 (sonde externe : une panne franche est toujours mesurée comme indisponible ; jeton
# d'exploitation jamais en argument, jamais en clair sur http). Revues de code et review de a56ada4 (MEDIUM « code:00 »),
# revue sécurité secu_a56ada4 (LOW jeton).
RSpec.describe "script/ops/sonde-disponibilite.sh (DISP-01)", type: :task do
  let(:script) { Rails.root.join("script/ops/sonde-disponibilite.sh").to_s }
  let(:dir) { Pathname(Dir.mktmpdir("sonde")) }
  let(:out) { dir.join("mesures.jsonl") }
  let(:env) { { "SEUIL_PROBE_RETRY_SECONDS" => "0" } }
  # Tous les jours, toute la journée : la minute de la mesure est toujours une minute ouvrée.
  let(:config) do
    { target_percent: 99.5, time_zone: "Europe/Zurich", business_days: (1..7).to_a, business_hours: [ "00:00", "23:59" ],
      probe_interval_seconds: 60, min_coverage_percent: 0.0, maintenance_notice_hours: 48, holidays: [] }
  end

  after { FileUtils.rm_rf(dir) }

  # Serveur HTTP minimal : renvoie toujours `status` et `body`, puis ferme la connexion.
  def serve(status, body)
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      loop do
        client = server.accept
        while (line = client.gets) && line != "\r\n"; end
        client.write("HTTP/1.1 #{status}\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
        client.close
      end
    rescue IOError, Errno::EBADF
      nil
    end
    yield "http://127.0.0.1:#{server.addr[1]}"
  ensure
    server&.close
    thread&.kill
  end

  def closed_port
    server = TCPServer.new("127.0.0.1", 0)
    server.addr[1].tap { server.close }
  end

  def probe!(base, extra_env = {})
    output, status = Open3.capture2e(env.merge(extra_env), "bash", script, base, out.to_s)
    [ output, status ]
  end

  def lines = out.read.lines.map { |line| JSON.parse(line) }

  # Rapport du mois de la mesure, la minute replacée à midi du même jour (indépendant de l'heure du passage de la suite).
  def report_of(journal_text)
    journal = Seuil::Availability.read_journal(StringIO.new(journal_text))
    zone = ActiveSupport::TimeZone[config[:time_zone]]
    samples = journal.samples.map { |s| s.with(at: zone.local(s.at.year, s.at.month, s.at.day, 12)) }
    Seuil::Availability.new(samples: samples, rejected: journal.rejected, config: config).report(samples.first.at.in_time_zone(zone).strftime("%Y-%m"))
  end

  it "hôte injoignable (port fermé) : ligne JSON valide, code « 000 », minute INDISPONIBLE dans le rapport" do
    _output, status = probe!("http://127.0.0.1:#{closed_port}")
    expect(status).to be_success
    expect(lines).to contain_exactly(include("ok" => false, "code" => "000", "check" => "up"))
    report = report_of(out.read)
    expect(report[:minutes]).to include(down: 1, up: 0)
    expect(report).to include(rejected_lines: 0, availability_percent: 0.0)
  end

  it "réponse 503 : ligne JSON valide, code « 503 », minute INDISPONIBLE ; un 200 reste disponible" do
    serve("503 Service Unavailable", "{}") { |base| probe!(base) }
    expect(lines.last).to include("ok" => false, "code" => "503")
    expect(report_of(out.read)[:minutes]).to include(down: 1, up: 0)

    out.delete
    serve("200 OK", "ok") { |base| probe!(base) }
    expect(lines.last).to include("ok" => true, "code" => "200")
    expect(report_of(out.read)[:minutes]).to include(down: 0, up: 1)
  end

  # Revue 33bf2b1 (LOW) : un réglage fautif du jeton ne rend jamais la sonde muette.
  it "jeton refusé (http, fichier en 0644) : /up mesuré quand même, /up/jobs écrit en échec, sortie 2" do
    token = dir.join("jeton").tap { |f| f.write("jeton-secret-de-sonde\n") }
    token.chmod(0o600)
    output, status = probe!("http://127.0.0.1:#{closed_port}", "SEUIL_OPS_TOKEN_FILE" => token.to_s)
    expect([ status.exitstatus, output ]).to match([ 2, include("non https") ])
    expect(lines.map { |l| l.values_at("check", "ok", "code") }).to eq([ [ "up", false, "000" ], [ "jobs", false, "000" ] ])

    out.delete
    token.chmod(0o644)
    output, status = probe!("https://127.0.0.1:#{closed_port}", "SEUIL_OPS_TOKEN_FILE" => token.to_s)
    expect([ status.exitstatus, output ]).to match([ 2, include("0600") ])
    expect(lines.map { |l| l["check"] }).to eq(%w[up jobs])
  end

  it "l'ancienne variable SEUIL_OPS_TOKEN est ignorée avec un avertissement" do
    output, status = probe!("http://127.0.0.1:#{closed_port}", "SEUIL_OPS_TOKEN" => "jeton-en-clair")
    expect(status).to be_success
    expect(output).to include("SEUIL_OPS_TOKEN est ignorée")
    expect(lines.map { |l| l["check"] }).to eq(%w[up])
  end

  it "jeton : passé à curl par -H @fichier, jamais en argument ni dans les mesures" do
    token = dir.join("jeton").tap { |f| f.write("jeton-secret-de-sonde\n") }
    # curl remplacé par un espion : il note ses arguments et le contenu du fichier d'en-tête passé par -H @fichier.
    token.chmod(0o600)
    bin = dir.join("bin").tap(&:mkpath)
    spy = dir.join("curl-args")
    bin.join("curl").write(<<~SH)
      #!/usr/bin/env bash
      printf '%s\\n' "$@" >> #{spy}
      for a in "$@"; do case "$a" in @*) cat "${a#@}" >> #{spy}.headers ;; esac; done
      printf '{"status":"ok"}\\n200 0.05'
    SH
    bin.join("curl").chmod(0o755)
    _output, status = probe!("https://seuil.example", "SEUIL_OPS_TOKEN_FILE" => token.to_s, "PATH" => "#{bin}:#{ENV.fetch('PATH')}")
    expect(status).to be_success
    expect(spy.read).not_to include("jeton-secret-de-sonde")
    expect(Pathname("#{spy}.headers").read).to eq("Authorization: Bearer jeton-secret-de-sonde\n")
    expect(lines.map { |l| l.values_at("check", "ok", "code") }).to eq([ [ "up", true, "200" ], [ "jobs", true, "200" ] ])
    expect(out.read).not_to include("jeton-secret-de-sonde")
  end
end
