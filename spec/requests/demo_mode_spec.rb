# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-01, INT-02, SECU-03 : en production, le factice n'est permis
# qu'en mode démonstration (SEUIL_DEMO_MODE=1) ; alors un bandeau « DÉMONSTRATION — données fictives » est sur chaque
# écran, et le mode est refusé dès qu'une entité réelle existe (démarrage et création d'entité).
RSpec.describe "Mode démonstration (SEUIL_DEMO_MODE)" do
  def with_fake_directory
    allow(Seuil.config).to receive(:dig).and_call_original
    safe = %i[access_control intranet sms teams].index_with("none").merge(wifi: "daily_passphrase", printing: "browser", messaging: "smtp")
    safe.each { |domain, name| allow(Seuil.config).to receive(:dig).with(:adapters, domain).and_return(name) }
    allow(Seuil.config).to receive(:dig).with(:adapters, :directory).and_return("fake")
  end

  it "refuse le factice en production sans le drapeau, l'admet avec, sur des entités fictives seulement" do
    with_fake_directory
    expect { Seuil::Adapters.production_guard!(production: true, demo: false) }.to raise_error(Seuil::Adapters::FakeInProduction)
    create(:tenant, :acme)
    expect { Seuil::Adapters.production_guard!(production: true, demo: true) }.not_to raise_error
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("inexistant")
    expect { Seuil::Adapters.production_guard!(production: true, demo: true) }.to raise_error(Seuil::Adapters::FakeInProduction, /inconnu/)
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    create(:tenant, slug: "client-reel", name: "Client réel SA")
    expect { Seuil::Adapters.production_guard!(production: true, demo: true) }
      .to raise_error(Seuil::Demo::OnRealTenant, /client-reel/)
  end

  it "refuse la création d'une entité réelle en mode démonstration" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    expect(build(:tenant, :globex)).to be_valid
    tenant = build(:tenant, slug: "client-reel", name: "Client réel SA")
    expect(tenant).not_to be_valid
    expect(tenant.errors[:name].join).to include("mode démonstration") # porté par le nom
    renamed = build(:tenant, slug: "acme", name: "Client réel SA") # slug fictif, nom réel
    expect(renamed).not_to be_valid
  end

  # Voie A d'Axionyx (16/11 19h50) : les entités du jeu de vente (seuil:showcase) sont admises au couple exact ; la
  # liste reste fermée : un identifiant ou un nom voisin est refusé. (28/11) : elles naissent sous
  # des noms neutres (« Votre entreprise », « Entité partenaire ») ; les noms d'une démo installée avant le 28/11 restent
  # admis au couple exact, le temps de sa remise à neuf (jamais un 503 de la garde sur la démo servie).
  it "admet Votre entreprise et Entité partenaire au couple exact, jamais un identifiant ou un nom voisin" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    expect(build(:tenant, slug: "demo", name: "Votre entreprise")).to be_valid
    expect(build(:tenant, slug: "demo-partenaire", name: "Entité partenaire")).to be_valid
    expect(build(:tenant, slug: "demo", name: "Démo SA")).to be_valid # démo installée avant le 28/11
    [ [ "demo2", "Votre entreprise" ], [ "demo-sa", "Votre entreprise" ], [ "demo", "Votre entreprise 2" ], [ "demo", "votre entreprise" ],
      [ "demo-partenaire", "Votre entreprise" ], [ "demo", "Entité partenaire" ], [ "demo-partenaire2", "Entité partenaire" ] ].each do |slug, name|
      expect(build(:tenant, slug: slug, name: name)).not_to be_valid, "#{slug} / #{name} admis"
    end
    expect(Seuil::Demo::FICTITIOUS).to be_frozen
    expect(Seuil::Demo::FICTITIOUS.keys).to eq(%w[acme globex demo demo-partenaire])
    expect(Seuil::Demo::FICTITIOUS.slice("demo", "demo-partenaire")).to eq("demo" => "Votre entreprise", "demo-partenaire" => "Entité partenaire")
  end

  it "montre le bandeau sur chaque gabarit d'écran en mode démonstration, jamais sans" do
    get "/app/session/new"
    expect(response.body).not_to include("data-testid=\"demo-banner\"")
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    { "app" => "/app/session/new", "kiosque" => "/kiosk", "lien visiteur" => "/visit/jeton-inconnu" }.each do |screen, path|
      get path
      expect([ screen, response.body ]).to match([ screen, include("DÉMONSTRATION — données fictives") ])
    end
  end

  it "refuse de servir en mode démonstration tant que le contrôle des entités n'a pas abouti (base illisible au démarrage)" do
    create(:tenant, slug: "client-reel", name: "Client réel SA") # avant le mode démonstration (qui en refuse la création)
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    Seuil::Demo.reset!
    get "/app/session/new"
    expect([ response.status, response.body ]).to eq([ 503, "Mode démonstration refusé" ])
    # Plus aucune entité réelle (l'ancre d'audit empêche de supprimer l'entité : elle devient l'entité fictive Globex SA).
    Tenant.where(slug: "client-reel").update_all(slug: "globex", name: "Globex SA") # rubocop:disable Rails/SkipsModelValidations
    get "/app/session/new"
    expect(response).to have_http_status(:ok)
    expect(Seuil::Demo).to be_verified
  ensure
    Seuil::Demo.reset!
  end

  # Régression de 63aa8c4 : le portail ne rattrape que son contrôle, jamais une erreur de
  # l'application (internal_outage_spec : une arrivée en base lecture seule doit lever ReadOnlyError).
  it "laisse passer toute erreur de l'application, mode démonstration éteint ou contrôle déjà abouti" do
    app = ->(_env) { raise ActiveRecord::ReadOnlyError, "écriture refusée" }
    expect { Seuil::Demo::Gate.new(app).call({}) }.to raise_error(ActiveRecord::ReadOnlyError)
    allow(Seuil::Demo).to receive_messages(enabled?: true, verified?: false, check!: true)
    expect { Seuil::Demo::Gate.new(app).call({}) }.to raise_error(ActiveRecord::ReadOnlyError)
    allow(Seuil::Demo).to receive(:check!).and_raise(ActiveRecord::ConnectionNotEstablished)
    expect(Seuil::Demo::Gate.new(app).call({}).first).to eq(503) # contrôle impossible : refus sans détail
    allow(Seuil::Demo).to receive(:check!).and_raise(Seuil::Demo::OnRealTenant, "entité réelle")
    expect(Seuil::Demo::Gate.new(app).call({}).first).to eq(503) # démonstration active sur une entité réelle : refus
  end
end
