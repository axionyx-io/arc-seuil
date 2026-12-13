# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : DISP-02 (résilience : coupe-circuit des intégrations ; revue sécurité MEDIUM-1 de 2a6bf76)
RSpec.describe Seuil::CircuitBreaker do
  let(:infra) { Class.new(StandardError) }
  let(:refused) { Class.new(StandardError) }
  let(:now) { [ 1000.0 ] }

  before { allow(described_class).to receive(:monotonic) { now.first } }

  def attempt(key = "k", error: infra)
    described_class.call(key, errors: [ infra, refused ], trip_on: [ infra ], fallback: ->(why) { why }) { raise error }
  end

  it "ne s'ouvre qu'au seuil de 3 pannes d'infrastructure dans la fenêtre de 30 s" do
    2.times { attempt }
    expect(described_class.open?("k")).to be(false)
    now[0] += 31 # les deux premières sortent de la fenêtre
    2.times { attempt }
    expect(described_class.open?("k")).to be(false)
    attempt
    expect(described_class.open?("k")).to be(true)
  end

  it "une erreur hors trip_on (entrée refusée) donne le repli sans jamais ouvrir" do
    expect(Array.new(50) { attempt(error: refused) }.uniq).to eq([ :failed ])
    expect(described_class.open?("k")).to be(false)
  end

  it "demi-ouverture : une seule sonde après le délai ; succès → fermé ; échec → rouvert" do
    3.times { attempt }
    now[0] += 31
    expect(described_class.admit("k")).to eq(:probe)
    expect(described_class.admit("k")).to eq(:open) # un second appel pendant la sonde reste en mode dégradé
    described_class.release_probe!("k")
    expect(described_class.call("k", errors: [ infra ]) { :ok }).to eq(:ok)
    expect(described_class.open?("k")).to be(false)
    3.times { attempt }
    now[0] += 31
    attempt # sonde échouée
    expect(described_class.open?("k")).to be(true)
  end

  it "les clés sont indépendantes" do
    3.times { attempt("acme") }
    expect([ described_class.open?("acme"), described_class.open?("globex") ]).to eq([ true, false ])
  end
end
