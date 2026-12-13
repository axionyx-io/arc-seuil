# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-03, V2-21, V2-22 (assistant d'installation, écran 5 « Passer » : messagerie non
# reliée). Rien n'est envoyé, jamais « envoyé » : refus définitif sans relance, notification en échec visible ; le
# démarrage en production accepte « none ».
RSpec.describe Seuil::Adapters::Messaging::None do
  it "refuse toute remise, sans relance, et se dit non reliée" do
    adapter = Seuil::Adapters.for(:messaging, name: "none")
    expect { adapter.deliver(Mail.new(to: "a@exemple.ch")) }.to raise_error(Seuil::Adapters::Messaging::Base::Rejected, "messagerie non reliée")
    expect([ adapter.mode, adapter.simulated?, adapter.healthy? ]).to eq([ "none", false, false ])
    expect(Seuil::Adapters.known?(:messaging, "none")).to be(true)
  end

  it "est accepté au démarrage en production (aucun domaine sur fake)" do
    allow(Seuil.config).to receive(:dig).and_call_original
    %i[directory access_control intranet sms teams mailbox messaging].each { |d| allow(Seuil.config).to receive(:dig).with(:adapters, d).and_return("none") }
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    allow(Seuil.config).to receive(:dig).with(:adapters, :printing).and_return("browser")
    expect { Seuil::Adapters.production_guard!(production: true, demo: false) }.not_to raise_error
  end
end
