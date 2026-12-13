# frozen_string_literal: true

require "rails_helper"
require "yaml"

# Exigences couvertes : V2-21, V2-22 (Axionyx 10/12 08h07 puis 08h10, geste de relecture2) : sur le chemin de
# l'exploitant (compose.community.yaml), une image construite sur place n'est jamais cherchée dans un registre ; sans
# pull_policy: build, « docker compose up -d » (sans --build) affiche « pull access denied » à chaque service.
# compose.yaml (développement) : seuls ci et openldap le portent ; jamais l'ancre x-app (web, jobs, recette-web), qui
# reconstruirait et retaguerait l'image de dev COMMUNE à chaque compose run de n'importe quel worktree.
RSpec.describe "Images locales jamais tirées d'un registre (pull_policy: build)", type: :task do
  def services(path) = YAML.safe_load(Rails.root.join(path).read, aliases: true).fetch("services")
  def policies(path, names) = services(path).slice(*names).transform_values { |service| service["pull_policy"] }

  it "compose.community.yaml : les 5 services construits sur place portent pull_policy: build" do
    built = services("compose.community.yaml").select { |_, service| service.key?("build") }.keys
    expect(built.sort).to eq(%w[config installer jobs migrate web])
    expect(policies("compose.community.yaml", built)).to eq(built.index_with("build"))
  end

  it "compose.yaml : ci et openldap seulement ; jamais l'image de dev commune (x-app)" do
    expect(policies("compose.yaml", %w[ci openldap web jobs recette-web]))
      .to eq("ci" => "build", "openldap" => "build", "web" => nil, "jobs" => nil, "recette-web" => nil)
  end
end
