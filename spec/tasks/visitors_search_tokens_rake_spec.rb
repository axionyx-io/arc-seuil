# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : VIS-10, SECU-01 (lot C ; mesure de la migration). Les fiches existantes
# reçoivent leurs jetons de recherche par la tâche relançable seuil:visitors:search_tokens (la migration ne crée que la
# table) : par entité et par lots, jetons chiffrés comme par le modèle (la recherche les trouve), idempotente, reprise
# par FROM_ID, rien d'une fiche affiché.
RSpec.describe "Tâche seuil:visitors:search_tokens", :roles, type: :request do
  let!(:acme) { create(:tenant, :acme) }
  let!(:globex) { create(:tenant, :globex) }

  before { Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:visitors:search_tokens") }

  def run(env = {})
    Rake::Task["seuil:visitors:search_tokens"].reenable
    output = StringIO.new
    $stdout = output
    saved = env.keys.to_h { |key| [ key, ENV.fetch(key, nil) ] }
    env.each { |key, value| ENV[key] = value }
    Rake::Task["seuil:visitors:search_tokens"].invoke
    output.string
  ensure
    $stdout = STDOUT
    saved&.each { |key, value| ENV[key] = value }
  end

  # Fiches d'avant la migration : aucun jeton.
  def legacy(tenant, first, last, company = nil)
    with_tenant(tenant) do
      create(:visitor, first_name: first, last_name: last, company: company).tap { |v| VisitorSearchToken.where(visitor_id: v.id).delete_all }
    end
  end

  it "remplit les jetons de chaque entité par lots, chiffrés et trouvés par la recherche, sans rien afficher d'une fiche" do
    marie = legacy(acme, "Marie", "Fontaine", "Radium SA")
    legacy(acme, "Émile", "Zola")
    legacy(globex, "Marc", "Fontana")
    printed = run
    expect(printed).to include("acme : 2 fiches, 5 jetons").and include("globex : 1 fiches, 2 jetons")
    expect(printed).not_to include("Fontaine", "Marie", "Zola", "Fontana")
    raw = VisitorSearchToken.connection.select_all("SELECT token FROM visitor_search_tokens").rows.flatten.join(" ")
    expect(raw).not_to match(/\b(fon|mar|rad|zol|emi)\b/)
    found, = with_tenant(acme) { Visitor.search_prefix("fon") }
    expect(with_tenant(acme) { found.pluck(:id) }).to eq([ marie.id ]) # jamais Globex
  end

  it "est idempotente et reprend une entité après un identifiant donné" do
    first = legacy(acme, "Marie", "Fontaine")
    second = legacy(acme, "Paul", "Dupont")
    run
    run
    expect(with_tenant(acme) { VisitorSearchToken.where(visitor_id: [ first.id, second.id ]).count }).to eq(4)
    with_tenant(acme) { VisitorSearchToken.delete_all }
    expect(run("TENANT" => "acme", "FROM_ID" => first.id.to_s)).to include("acme : 1 fiches, 2 jetons")
    expect(with_tenant(acme) { VisitorSearchToken.distinct.pluck(:visitor_id) }).to eq([ second.id ])
  end
end
