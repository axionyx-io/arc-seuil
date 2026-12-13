# frozen_string_literal: true

require "rails_helper"

RSpec.describe Policy do
  let(:acme) { create(:tenant, :acme) }

  around { |example| with_tenant(acme) { example.run } }

  it "versionne par type et refuse deux versions identiques (ADM-07)" do
    create(:policy, kind: "safety", version: 1)
    expect(build(:policy, kind: "safety", version: 1)).not_to be_valid
    expect(build(:policy, kind: "safety", version: 2)).to be_valid
    expect(build(:policy, kind: "secret")).not_to be_valid
    expect(build(:form_field, kind: "list", options: nil)).not_to be_valid
    expect(build(:form_field, kind: "list", options: %w[a b])).not_to be_valid # valeurs sans libellé (ADM-05)
    expect(build(:form_field, kind: "list", options: [ { "value" => "a", "label_i18n" => { "fr" => "A" } } ])).to be_valid
  end

  it "n'accepte qu'une marque d'appel par passage et par évacuation (URG-03)" do
    mark = create(:roll_call_mark)
    expect(build(:roll_call_mark, evacuation: mark.evacuation, check_in: mark.check_in)).not_to be_valid
    expect(create(:policy).title(:de)).to eq("Hausordnung")
  end
end
