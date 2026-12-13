# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261212100000_add_job_title_to_visitors")

# Exigences couvertes : ADM-05, RGPD-02, RGPD-04, VIS-10
# Point 2 de la fiche V2 (« Je suis déjà venu·e » : la fiche du contact) : la FONCTION de la personne, champ standard
# `job_title` chiffré sur la fiche, MASQUÉ par défaut (aucun formulaire d'une entité existante ne change), porté par le
# carnet, l'import, l'export RGPD, et vidé par la purge.
RSpec.describe Visitor, "#job_title" do
  let(:acme) { create(:tenant, :acme) }

  around do |example|
    verbose = ActiveRecord::Migration.verbose
    ActiveRecord::Migration.verbose = false
    with_tenant(acme) { example.run }
  ensure
    ActiveRecord::Migration.verbose = verbose
  end

  it "est chiffrée en base, jamais en clair" do
    visitor = create(:visitor, last_name: "Curie", job_title: "Responsable sécurité")
    raw = ActiveRecord::Base.connection.select_value("SELECT job_title FROM visitors WHERE id = #{visitor.id}")
    expect(raw).not_to include("Responsable")
    expect(visitor.reload.job_title).to eq("Responsable sécurité")
  end

  it "est un champ standard masqué par défaut, installé sur tout nouveau type" do
    expect(FormField::STANDARD.fetch("job_title")).to include(kind: "text", requirement: "hidden")
    type = create(:visitor_type).tap(&:install_standard_fields!)
    field = type.form_fields.find_by(key: "job_title")
    expect(field).to be_present
    expect(field).to be_hidden
    expect(field.label("de")).to eq("Funktion")
  end

  it "masquée : ignorée par le formulaire ; activée : rangée dans l'identité (la fiche)" do
    type = create(:visitor_type).tap(&:install_standard_fields!)
    answers = { "first_name" => "Marie", "last_name" => "Curie", "job_title" => "Chimiste" }
    hidden = FormAnswers.new(type, answers, screens: %w[identity])
    expect(hidden).to be_valid
    expect(hidden.identity).not_to have_key("job_title")

    type.form_fields.find_by(key: "job_title").update!(requirement: "optional")
    shown = FormAnswers.new(type.reload, answers, screens: %w[identity])
    expect(shown).to be_valid
    expect(shown.identity).to include("job_title" => "Chimiste")
  end

  it "la migration ajoute le champ MASQUÉ à chaque type existant, en dernier, sans toucher aux autres ; relançable" do
    type = create(:visitor_type)
    type.form_fields.where(key: "job_title").delete_all
    before = type.form_fields.order(:position).pluck(:key, :requirement, :position)

    AddJobTitleToVisitors.new.add_job_title_fields!
    AddJobTitleToVisitors.new.add_job_title_fields!

    fields = type.form_fields.reload.order(:position)
    expect(fields.where(key: "job_title").count).to eq(1)
    expect(fields.last.key).to eq("job_title")
    expect(fields.last.requirement).to eq("hidden")
    expect(fields.where.not(key: "job_title").pluck(:key, :requirement, :position)).to eq(before)
  end

  it "la purge (anonymisation) la vide" do
    visitor = create(:visitor, first_name: "Marie", last_name: "Curie", job_title: "Chimiste")
    RetentionPurge.new.send(:anonymize_visitor!, visitor)
    expect(visitor.reload.job_title).to be_nil
  end

  it "l'export RGPD de la personne la porte (avec la civilité)" do
    visitor = create(:visitor, salutation: "ms", first_name: "Marie", last_name: "Curie", job_title: "Chimiste")
    identity = DataSubject.new(visitor).export[:identity]
    expect(identity).to include("job_title" => "Chimiste", "salutation" => "ms")
  end

  it "l'import du carnet lit la colonne Fonction (FR, DE, EN)" do
    upload = ->(content) { Rack::Test::UploadedFile.new(StringIO.new(content.b), "text/csv", original_filename: "liste.csv") }
    { "Nom;Fonction\nCurie;Chimiste\n" => "Chimiste", "Nachname;Funktion\nCurie;Chemikerin\n" => "Chemikerin",
      "Last name;Job title\nCurie;Chemist\n" => "Chemist" }.each do |content, job_title|
      expect(VisitorImport.new(upload.call(content)).call.rows).to eq([ { "last_name" => "Curie", "job_title" => job_title } ])
    end
  end
end
