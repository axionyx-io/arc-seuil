# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : CDC §7.6 (documentation livrée et exploitable ; plan du lot 3, B16 : « liens et commandes de la
# doc exécutés par un contrôle automatique »). Pour tous les documents versionnés (README, guides, ADR, recettes,
# plans ; un dossier de docs/ ignoré par .gitignore, non versionné, est exclu) :
#   - chaque lien relatif mène à un fichier existant, et chaque ancre à un titre de ce fichier ;
#   - chaque script bin/… cité existe et est exécutable, chaque tâche « bin/rails seuil:… » citée est définie ;
#   - chaque route du guide de l'API (docs/api.md) répond réellement avec un jeton de l'entité.
RSpec.describe "Documentation : liens, commandes et routes vérifiés (§7.6)", type: :request do
  # rubocop:disable RSpec/LeakyConstantDeclaration
  UNVERSIONED_DOCS = Rails.root.join(".gitignore").read.lines.map(&:strip).grep(%r{\A/docs/[^*]+/\z}).freeze
  DOCS = (Dir[Rails.root.join("*.md")] + Dir[Rails.root.join("docs/**/*.md")])
           .reject { |f| UNVERSIONED_DOCS.any? { |dir| f.include?(dir) } }.sort.freeze
  # rubocop:enable RSpec/LeakyConstantDeclaration

  def relative(path) = path.delete_prefix("#{Rails.root}/")
  def prose(text) = text.gsub(/^```.*?^```/m, "") # les blocs de code ne contiennent pas de liens Markdown

  # Ancre d'un titre selon GitHub : minuscules, ponctuation retirée (lettres accentuées gardées), espaces → tirets.
  def anchor(heading) = heading.strip.downcase.gsub(/[^\p{L}\p{N}\s_-]/, "").tr(" ", "-")

  def broken_links(files)
    files.flat_map do |file|
      prose(File.read(file)).scan(/\[[^\]]*\]\(([^)\s]+)\)/).flatten.filter_map do |target|
        next if target.match?(%r{\A(https?:|mailto:)})

        path, fragment = target.split("#", 2)
        dest = path.empty? ? file : File.expand_path(path, File.dirname(file))
        next "#{relative(file)} → #{target} (fichier absent)" unless File.exist?(dest)
        next unless fragment && dest.end_with?(".md")

        headings = prose(File.read(dest)).scan(/^#+\s+(.+)$/).flatten.map { |h| anchor(h) }
        "#{relative(file)} → #{target} (ancre absente)" unless headings.include?(fragment)
      end
    end
  end

  it "ne contient aucun lien relatif ni aucune ancre cassés" do
    expect(DOCS.size).to be > 40
    expect(broken_links(DOCS)).to eq([])
  end

  it "détecte un lien ou une ancre cassés (contrôle négatif)" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "cible.md"), "# Titre présent\n")
      File.write(File.join(dir, "page.md"), "[ok](cible.md#titre-présent) [a](absent.md) [b](cible.md#titre-absent)\n")
      expect(broken_links([ File.join(dir, "page.md") ]).map { |l| l[/\((.+)\)\z/, 1] }).to eq([ "fichier absent", "ancre absente" ])
    end
  end

  it "ne cite que des scripts bin/ existants et exécutables, et des tâches seuil: définies" do
    text = DOCS.map { |f| File.read(f) }.join("\n")
    scripts = text.scan(%r{(?<![\w/.-])bin/([a-z][a-z0-9_-]*)}).flatten.uniq
    expect(scripts).to include("setup", "ci", "backup", "restore")
    missing = scripts.reject { |name| File.executable?(Rails.root.join("bin", name)) }
    expect(missing).to eq([])

    Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:erd")
    tasks = text.scan(/bin\/rails\s+"?(seuil:[a-z_:]+[a-z_])/).flatten.uniq
    expect(tasks).to include("seuil:api_tokens:issue", "seuil:audit:verify")
    expect(tasks.reject { |name| Rake::Task.task_defined?(name) }).to eq([])
  end

  it "fait répondre chaque route du guide de l'API avec un jeton de l'entité" do
    acme = create(:tenant, :acme)
    site = create(:site, tenants: [ acme ])
    _, token = ActsAsTenant.with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Guide") }
    routes = File.read(Rails.root.join("docs/api.md")).scan(%r{^\| `GET (/api/v1/[^`]+)`}).flatten
    expect(routes).to eq(%w[/api/v1/ping /api/v1/sites /api/v1/sites/{public_id} /api/v1/announcements /api/v1/announcements.rss])
    statuses = routes.to_h do |route|
      get route.sub("{public_id}", site.public_id), headers: { "Authorization" => "Bearer #{token}" }
      [ route, [ response.status, response.media_type ] ]
    end
    expect(statuses.values.map(&:first)).to all(eq(200))
    expect(statuses["/api/v1/announcements.rss"].last).to eq("application/rss+xml")
    get "/api-docs/v1/openapi.yaml"
    expect(response).to have_http_status(:ok)
  end
end
