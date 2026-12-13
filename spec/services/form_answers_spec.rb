# frozen_string_literal: true

require "rails_helper"

RSpec.describe FormAnswers do
  let(:acme) { create(:tenant, :acme) }
  let(:visitor_type) do
    with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      type.form_fields.find_by!(key: "phone").update!(requirement: "optional")
      type.form_fields.create!(key: "vehicle", kind: "list", requirement: "required", label_i18n: { "fr" => "Véhicule" },
                               options: [ { "value" => "car", "label_i18n" => { "fr" => "Voiture" } } ])
      type.form_fields.create!(key: "ppe", kind: "boolean", requirement: "optional", label_i18n: { "fr" => "EPI" })
      type.form_fields.create!(key: "since", kind: "date", requirement: "optional", label_i18n: { "fr" => "Depuis" })
      type.form_fields.create!(key: "secret", kind: "text", requirement: "hidden", label_i18n: { "fr" => "Masqué" })
      type
    end
  end

  def answers(values, **) = with_tenant(acme) { described_class.new(visitor_type.reload, values, **) }

  it "sépare l'identité des champs personnalisés et ignore les champs masqués" do
    form = answers({ "first_name" => " Marie ", "last_name" => "Curie", "vehicle" => "car", "ppe" => "1", "since" => "2026-10-22",
                     "secret" => "ne doit pas passer", "pirate" => "x" })
    expect(form).to be_valid
    expect(form.identity).to eq("first_name" => "Marie", "last_name" => "Curie")
    expect(form.custom).to eq("vehicle" => "car", "ppe" => true, "since" => "2026-10-22")
  end

  it "signale un champ obligatoire vide avec un message traduit" do
    form = answers({ "first_name" => "", "last_name" => "Curie" })
    I18n.with_locale(:de) { expect(form).not_to be_valid }
    expect(form.errors.keys).to contain_exactly("first_name", "vehicle")
    I18n.with_locale(:fr) do
      form.valid?
      expect(form.messages).to include("Prénom : obligatoire")
    end
  end

  it "refuse une valeur hors liste, une date, un booléen, un e-mail et un téléphone mal formés, un texte trop long" do
    form = answers({ "first_name" => "M", "last_name" => "x" * 201, "vehicle" => "tank", "ppe" => "peut-être", "since" => "22.10.2026",
                     "email" => "pas-un-mail", "phone" => "<script>" })
    expect(form).not_to be_valid
    expect(form.errors.keys).to contain_exactly("last_name", "vehicle", "ppe", "since", "email", "phone")
  end

  it "ne valide que les écrans demandés" do
    expect(answers({ "first_name" => "M", "last_name" => "C" }, screens: %w[identity])).to be_valid
    expect(answers({ "vehicle" => "car" }, screens: %w[form])).to be_valid
  end
end
