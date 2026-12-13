# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10, SECU-01, DISP-01 (exigence d'Axionyx du 28/11 12h58, lot C).
# Le remplissage des jetons de recherche n'est plus un geste manuel : VisitorSearchTokensJob (récurrent, unique) remplit
# par lots les entités non marquées terminées, puis les marque ; un passage suivant ne fait rien. Tant qu'une fiche
# n'est pas remplie, la recherche du carnet la trouve comme l'ancien code (nom de famille, nom complet, entreprise) :
# jamais un résultat vide là où l'ancien code trouvait.
RSpec.describe VisitorSearchTokensJob, :roles do
  let!(:acme) { create(:tenant, :acme) }
  let!(:globex) { create(:tenant, :globex) }

  # Fiche d'avant la migration : aucun jeton, entité non marquée.
  def legacy(tenant, first, last, company = nil)
    with_tenant(tenant) do
      create(:visitor, first_name: first, last_name: last, company: company).tap { |v| VisitorSearchToken.where(visitor_id: v.id).delete_all }
    end
  end

  def search(tenant, query) = with_tenant(tenant) { Visitor.search_prefix(query).first.map(&:last_name) }

  before { Tenant.update_all(visitor_search_tokens_ready_at: nil, visitor_search_tokens_last_id: 0) } # rubocop:disable Rails/SkipsModelValidations

  it "trouve une fiche ancienne non remplie par son nom complet, son nom de famille ou son entreprise, comme l'ancien code" do
    legacy(acme, "Marie", "Fontaine", "Radium SA")
    expect([ search(acme, "Marie Fontaine"), search(acme, "fontaine"), search(acme, "radium sa") ]).to all(eq([ "Fontaine" ]))
    expect(search(acme, "Fon")).to be_empty # pas encore par son début
  end

  it "remplit par lots les entités non terminées, les marque terminées, et un second passage ne fait rien" do
    legacy(acme, "Marie", "Fontaine", "Radium SA")
    legacy(acme, "Paul", "Dupont")
    legacy(globex, "Marc", "Fontana")
    described_class.perform_now(batch: 1)
    expect(Tenant.where(visitor_search_tokens_ready_at: nil)).to be_empty
    expect(search(acme, "Fon")).to eq([ "Fontaine" ]) # après remplissage : par ses 3 premières lettres
    expect(search(acme, "Marie Fontaine")).to eq([ "Fontaine" ])
    expect(search(globex, "fon")).to eq([ "Fontana" ])

    allow(VisitorSearchToken).to receive(:backfill!).and_call_original
    described_class.perform_now
    expect(VisitorSearchToken).not_to have_received(:backfill!)
  end

  it "reprend une entité là où le passage précédent s'est arrêté, sans dépasser sa limite de lots" do
    ids = 3.times.map { |i| legacy(acme, "P#{i}", "Fontaine#{i}").id }
    described_class.perform_now(batch: 1, max_batches: 2)
    acme.reload
    expect(acme.visitor_search_tokens_ready_at).to be_nil
    expect(acme.visitor_search_tokens_last_id).to eq(ids[1])
    described_class.perform_now(batch: 1, max_batches: 2)
    expect(acme.reload.visitor_search_tokens_ready_at).to be_present
    expect(with_tenant(acme) { VisitorSearchToken.distinct.count(:visitor_id) }).to eq(3)
  end

  it "est récurrent et unique (une seule exécution à la fois)" do
    recurring = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
    expect(%w[development production].map { |env| recurring.dig(env, "visitor_search_tokens", "class") }).to all(eq("VisitorSearchTokensJob"))
    expect(described_class.concurrency_limit).to eq(1)
  end

  # Aucun chemin du code ne crée ou ne renomme une fiche sans ses jetons (callbacks contournés) : la marque « terminé »
  # d'une entité reste vraie après le remplissage.
  it "n'a aucun chemin d'écriture des fiches qui contourne les rappels du modèle" do
    sources = Dir[Rails.root.join("{app,lib,db/seeds}/**/*.{rb,rake}")].reject { |path| path.end_with?("visitor_search_token.rb") }
    bypass = /\bVisitor\b[^\n]*\.(?:insert_all!?|upsert_all|insert|upsert|update_all)\b|\bvisitor\.update_(?:columns?|attribute)\(|(?i:INSERT INTO `?visitors\b|UPDATE `?visitors\b)/
    offenders = sources.select { |path| File.read(path).match?(bypass) }
    expect(offenders.map { |path| path.delete_prefix("#{Rails.root}/") }).to eq([])
  end
end
