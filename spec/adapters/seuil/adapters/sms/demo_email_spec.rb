# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-12, NOT-07, URG-07 (refonte visuelle 27/11, points 9 et 18 ; ordre d'Axionyx du 27/11 21h07 :
# « Alors tu remplaces le SMS par un mail pour la démo. »). Adaptateur SMS de la démonstration : chaque SMS est remis par
# e-mail (texte exact), jamais présenté comme un vrai SMS ; il suit le contrat des adaptateurs SMS, ne fonctionne qu'en
# mode démonstration et se déclare simulé (refusé en production hors démonstration, comme le factice).
RSpec.describe Seuil::Adapters::Sms::DemoEmail do
  let(:adapter) { described_class.new }

  describe "en mode démonstration" do
    before { allow(Seuil::Demo).to receive(:enabled?).and_return(true) }

    it_behaves_like "un adaptateur SMS"

    it "se branche par le registre comme les autres adaptateurs" do
      expect(Seuil::Adapters.for(:sms, name: "demo_email")).to be_a(described_class)
      expect(Seuil::Adapters.known?(:sms, "demo_email")).to be(true)
    end
  end

  it "se déclare simulé, jamais réel : mode « simulated », libellé propre" do
    expect([ adapter.simulated?, adapter.mode, adapter.label ]).to eq([ true, "simulated", "demo_email" ])
  end

  it "refuse tout envoi hors du mode démonstration (aucun contenu, aucun e-mail)" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(false)
    expect { adapter.send_sms(to: "+41790000000", body: "Exercice") }.to raise_error(Seuil::Adapters::Sms::Base::Error, /démonstration/)
    expect(ActionMailer::Base.deliveries).to be_empty
  end
end
