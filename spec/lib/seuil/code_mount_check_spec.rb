# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : DISP-05. Aucun service ne doit pouvoir écrire le code
# exécuté par bin/backup et bin/restore avec la clé de signature ; compose.production.yaml en est la référence.
RSpec.describe Seuil::CodeMountCheck do
  let(:repo) { "/srv/seuil" }
  let(:checker) { described_class.new(repo) }

  def bind(source, target, read_only: nil) = { "type" => "bind", "source" => source, "target" => target, "read_only" => read_only }.compact

  # Forme courte de compose (« source:cible[:ro] ») vers la forme résolue de `docker compose config`.
  def resolve(volume)
    return volume.merge("source" => File.expand_path(volume["source"], repo)) if volume.is_a?(Hash)

    source, target, mode = volume.split(":")
    return { "type" => "volume", "source" => source, "target" => target } unless source.start_with?(".", "/")

    bind(File.expand_path(source, repo), target, read_only: mode == "ro" || nil)
  end

  it "signale chaque service qui monte le dépôt en écriture, pas seulement web (pile de développement)" do
    config = { "services" => {
      "web" => { "volumes" => [ bind(repo, "/app"), { "type" => "volume", "source" => "seuil_bundle", "target" => "/bundle" } ] },
      "jobs" => { "volumes" => [ bind(repo, "/app") ] },
      "mysql" => { "volumes" => [ bind("#{repo}/docker/mysql/my.cnf", "/etc/mysql/conf.d/seuil.cnf", read_only: true) ] }
    } }
    expect(checker.offending(config)).to eq([ [ "web", repo, "/app" ], [ "jobs", repo, "/app" ] ])
  end

  it "signale un sous-dossier du code monté en écriture, accepte tmp/, log/, storage/ et ce qui est hors du dépôt" do
    config = { "services" => { "web" => { "volumes" => [
      bind(repo, "/app", read_only: true), bind("#{repo}/bin", "/app/bin"), bind("#{repo}/lib", "/app/lib"),
      bind("#{repo}/tmp", "/app/tmp"), bind("#{repo}/log", "/app/log"), bind("#{repo}/storage", "/app/storage"),
      bind("#{repo}/storage-copie", "/x"), bind("/var/backups", "/backups"), bind("/srv/seuil-autre", "/autre")
    ] } } }
    expect(checker.offending(config).map(&:second)).to eq([ "#{repo}/bin", "#{repo}/lib", "#{repo}/storage-copie" ])
  end

  it "accepte les montages de compose.production.yaml pour tous les services qui montent le code" do
    reference = YAML.safe_load_file(Rails.root.join("compose.production.yaml"), aliases: true)
    services = reference.fetch("services").transform_values { |s| { "volumes" => s.fetch("volumes").map { |v| resolve(v) } } }
    expect(services.keys).to include("web", "jobs")
    expect(services.dig("web", "volumes").first).to eq(bind(repo, "/app", read_only: true))
    expect(checker.offending("services" => services)).to eq([])
  end

  it "s'utilise en ligne de commande : code 1 et la liste des montages en cause" do
    json = { "services" => { "jobs" => { "volumes" => [ bind(repo, "/app") ] } } }.to_json
    out, status = Open3.capture2e("ruby", Rails.root.join("lib/seuil/code_mount_check.rb").to_s, repo, stdin_data: json)
    expect([ status.exitstatus, out ]).to eq([ 1, "jobs : #{repo} → /app (écriture)\n" ])
  end
end
