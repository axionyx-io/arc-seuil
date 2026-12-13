# frozen_string_literal: true

require "rails_helper"

RSpec.describe Seuil::Adapters::Sms::Fake do
  let(:adapter) { described_class.new }

  it_behaves_like "un adaptateur SMS"

  it "conserve le contenu envoyé pour les tests" do
    adapter.send_sms(to: "+41790000000", body: "Exercice d'évacuation")
    expect(adapter.outbox.last[:body]).to eq("Exercice d'évacuation")
  end
end
