# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-03, ADM-01, KIO-01 (décision D1 d'Axionyx du 27/11 23h33, refonte visuelle point 23) : sur la
# démo, l'entité fictive « demo » peut être PRÉSENTÉE sous le nom du client (ex. « Client Exemple SA ») par l'écran « Entité », si
# l'exploitant l'a déclaré dans le .env de la démo (SEUIL_DEMO_PRESENTED_AS="demo=Client Exemple SA"). La garde reste une liste
# FERMÉE : sans la variable, le nom est refusé ; avec, seul le couple EXACT est admis ; aucun autre identifiant, aucun
# identifiant hors de la liste, aucune variable mal formée ; le démarrage refuse toujours une entité réelle.
RSpec.describe "Mode démonstration : nom de présentation déclaré (D1)" do
  around do |example|
    previous = ENV.fetch("SEUIL_DEMO_PRESENTED_AS", nil)
    example.run
  ensure
    previous.nil? ? ENV.delete("SEUIL_DEMO_PRESENTED_AS") : ENV["SEUIL_DEMO_PRESENTED_AS"] = previous
    Seuil::Demo.reset!
  end

  before { allow(Seuil::Demo).to receive(:enabled?).and_return(true) }

  def presented(value) = value.nil? ? ENV.delete("SEUIL_DEMO_PRESENTED_AS") : ENV["SEUIL_DEMO_PRESENTED_AS"] = value

  it "refuse le nom du client sans la variable" do
    presented(nil)
    expect(build(:tenant, slug: "demo", name: "Client Exemple SA")).not_to be_valid
  end

  it "admet le couple exact déclaré, et seulement lui" do
    presented("demo=Client Exemple SA")
    expect(build(:tenant, slug: "demo", name: "Client Exemple SA")).to be_valid
    expect(build(:tenant, slug: "demo", name: "Votre entreprise")).to be_valid # le jeu d'origine reste admis
    expect(build(:tenant, slug: "demo", name: "Client Exemple SA ")).not_to be_valid # nom voisin
    expect(build(:tenant, slug: "demo-partenaire", name: "Client Exemple SA")).not_to be_valid # autre identifiant
    expect(build(:tenant, slug: "client-reel", name: "Client réel SA")).not_to be_valid
  end

  it "ignore une déclaration hors de la liste fermée ou mal formée" do
    { "client-reel=Client Exemple SA" => [ "client-reel", "Client Exemple SA" ], "demo" => [ "demo", "" ], "demo=" => [ "demo", "" ],
      "=Client Exemple SA" => [ "", "Client Exemple SA" ], "demo=Client Exemple SA;acme=X" => [ "demo", "Client Exemple SA;acme=X" ],
      "demo=#{'X' * 121}" => [ "demo", "X" * 121 ] }.each do |raw, (slug, name)|
      presented(raw)
      expect(Seuil::Demo.fictitious?(slug, name)).to be(false), raw
    end
  end

  # Décision D4 d'Axionyx (28/11 02h03) : DEUX entrées au plus (l'entité présentée et l'entité voisine du hall partagé),
  # identifiants distincts de la liste fermée ; trois entrées ou un identifiant en double : toute la variable est ignorée.
  it "admet deux entrées distinctes, jamais trois ni un identifiant en double" do
    presented("demo=Client Exemple SA;demo-partenaire=Partenaire Exemple SA")
    expect(build(:tenant, slug: "demo", name: "Client Exemple SA")).to be_valid
    expect(build(:tenant, slug: "demo-partenaire", name: "Partenaire Exemple SA")).to be_valid
    expect(build(:tenant, slug: "demo-partenaire", name: "Client Exemple SA")).not_to be_valid
    presented("demo=A SA;demo-partenaire=B SA;acme=C SA")
    expect(Seuil::Demo.fictitious?("demo", "A SA")).to be(false)
    presented("demo=A SA;demo=B SA")
    expect(Seuil::Demo.fictitious?("demo", "A SA")).to be(false)
    presented("demo=A SA;client-reel=B SA")
    expect(Seuil::Demo.fictitious?("demo", "A SA")).to be(false)
  end

  it "laisse le démarrage refuser une entité réelle, même avec la variable" do
    presented("demo=Client Exemple SA")
    create(:tenant, slug: "demo", name: "Client Exemple SA")
    expect { Seuil::Demo.check! }.not_to raise_error
    allow(Seuil::Demo).to receive(:enabled?).and_return(false) # entité réelle déjà en base avant le mode démonstration
    create(:tenant, slug: "client-reel", name: "Client réel SA")
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    expect { Seuil::Demo.check! }.to raise_error(Seuil::Demo::OnRealTenant, /client-reel/)
  end
end
