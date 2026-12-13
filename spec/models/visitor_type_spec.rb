# frozen_string_literal: true

require "rails_helper"

RSpec.describe VisitorType do
  let(:acme) { create(:tenant, :acme) }

  it "installe cinq types et leurs champs standard, de façon idempotente" do
    with_tenant(acme) do
      2.times { described_class.install_defaults! }
      expect(described_class.ordered.pluck(:key)).to eq(%w[visitor contractor group delivery candidate])
      expect(described_class.find_by!(key: "group").form_fields.standard.count).to eq(7) # V2-4 : civilité facultative ; point 2 de la fiche V2 : fonction (masquée)
      expect(FormField.count).to eq(35) # 5 types × 7 champs standard (civilité V2-4, fonction du point 2 de la fiche V2)
      expect(described_class.find_by!(key: "group")).to have_attributes(send_wifi: false, send_policy: false)
      expect(Journey::Published.for(described_class.find_by!(key: "group")).steps).not_to include("policy")
    end
  end

  it "exige un parcours connu, sans doublon, de l'identité au récapitulatif" do
    with_tenant(acme) do
      expect(build(:visitor_type, flow: %w[identity host photo policy summary])).to be_valid
      [ %w[identity summary summary], %w[host identity summary], %w[identity host], %w[identity video summary], %w[identity policy summary], "identity", nil ].each do |flow|
        expect(build(:visitor_type, flow: flow)).not_to be_valid, flow.inspect
      end
    end
  end

  it "exige un nom en français et refuse une langue inconnue" do
    with_tenant(acme) do
      expect(build(:visitor_type, name_i18n: { "de" => "Besucher" })).not_to be_valid
      expect(build(:visitor_type, name_i18n: { "fr" => "Visiteur", "it" => "Visitatore" })).not_to be_valid
      expect(build(:visitor_type, name_i18n: { "fr" => "Visiteur" }).name(:en)).to eq("Visiteur")
    end
  end
end
