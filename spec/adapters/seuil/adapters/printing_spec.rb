# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes (tableau de recette du lot 2) : INT-06, REC-07.

RSpec.describe Seuil::Adapters::Printing do
  describe Seuil::Adapters::Printing::Fake do
    let(:adapter) { described_class.new }

    it_behaves_like "un adaptateur d'impression"
  end

  describe Seuil::Adapters::Printing::Browser do
    let(:adapter) { described_class.new }

    it_behaves_like "un adaptateur d'impression"

    it "est l'adaptateur d'impression par défaut (Q3) et délègue l'impression au navigateur" do
      expect(Seuil::Adapters.for(:printing)).to be_a(described_class)
      job = adapter.print_label(StringIO.new("%PDF"), printer: adapter.printers(Struct.new(:name).new("Siège")).first)
      expect(job.status).to eq("handed_to_browser")
    end
  end
end
