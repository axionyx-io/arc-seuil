# frozen_string_literal: true

require "rails_helper"
require "yaml"

# Exigences couvertes : DISP-05, PERF-01
# Décision d'Axionyx du 28/11 (12h28) : la configuration PRODUIT garde la durabilité
# complète de MySQL (innodb_flush_log_at_trx_commit = 1 : aucune transaction confirmée perdue, même sur panne de
# l'hôte). Garde : my.cnf vaut 1, et aucun fichier compose versionné ne monte d'autre configuration de MySQL ni ne passe
# une autre valeur à mysqld.
RSpec.describe "Durabilité de MySQL : produit à 1", type: :task do
  def setting = /innodb[-_]flush[-_]log[-_]at[-_]trx[-_]commit\s*=\s*(\S+)/
  def values_in(path) = Rails.root.join(path).read.lines.grep_v(/\A\s*[#;]/).filter_map { |line| line[setting, 1] }

  # Fichiers compose suivis par git (compose.yaml, compose.production.yaml, banc de montée en charge…) ; sans dépôt git
  # lisible (worktree monté dans un conteneur), ceux de l'arbre, hors surcouche locale compose.override.yaml.
  def versioned_compose
    Dir.chdir(Rails.root) { `git ls-files -- '*compose*.yaml' '*compose*.yml' 2>/dev/null`.split("\n") }.presence ||
      Dir.glob("{,**/}*compose*.y{a,}ml", base: Rails.root).reject { |p| p.include?("node_modules") || p.include?("override") }
  end

  it "pose 1 dans docker/mysql/my.cnf (défaut produit)" do
    expect(values_in("docker/mysql/my.cnf")).to eq([ "1" ])
  end

  it "ne monte que my.cnf dans les fichiers compose versionnés et n'y passe aucune autre valeur à mysqld" do
    files = versioned_compose
    expect(files).to include("compose.yaml", "compose.production.yaml")
    files.each do |path|
      text = Rails.root.join(path).read
      expect(text.scan(setting).flatten).to all(eq("1")), "#{path} change innodb_flush_log_at_trx_commit"
      mysql = YAML.safe_load(text, aliases: true).dig("services", "mysql") || {}
      expect(Array(mysql["volumes"]).grep(%r{/etc/mysql/conf\.d/})).to all(start_with("./docker/mysql/my.cnf:")), path
    end
  end
end
