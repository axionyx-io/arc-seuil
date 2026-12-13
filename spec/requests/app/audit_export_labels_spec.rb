# frozen_string_literal: true

require "rails_helper"
require "csv"

# Exigences couvertes : ADM-10, SECU-06 (export CSV du journal). (ordre d'Axionyx du 28/11, lot C) :
# l'export ne donnait que les codes (« settings.changed », « Tenant »), illisibles pour un lecteur. Deux colonnes
# LIBELLÉES dans la langue de l'utilisateur sont ajoutées EN FIN de ligne ; les codes restent à leur place pour les
# traitements. Chaque action du catalogue fermé et chaque type d'objet possible (app/frontend/app/audit_catalog.json)
# a son libellé serveur en FR, DE et EN, le même que l'écran Journal.
RSpec.describe "Journal d'audit : export CSV libellé (ADM-10)", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:catalog) { JSON.parse(Rails.root.join(Seuil::AuditCatalog::PATH).read) }

  before do
    map_groups!(acme)
    with_tenant(acme) { Seuil::Audit.record("settings.changed", subject: acme, after: { "champ" => "valeur" }) }
  end

  def export(locale)
    get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601, locale: locale }
    CSV.parse(response.body.delete_prefix("﻿"), col_sep: response.body.include?(";") ? ";" : ",")
  end

  it "ajoute en fin de ligne l'action et l'objet libellés dans la langue de l'utilisateur, codes gardés" do
    sign_in("b.keller")
    { "fr" => [ "Action (libellé)", "Objet (libellé)", "Réglages modifiés", "Entité" ],
      "de" => [ "Aktion (Bezeichnung)", "Objekt (Bezeichnung)" ],
      "en" => [ "Action (label)", "Subject (label)" ] }.each do |locale, (action_head, subject_head, action_label, subject_label)|
      rows = export(locale)
      expect(rows.first.first(7)).to eq(I18n.t("exports.audit.headers", locale: locale).first(7)) # codes à leur place
      expect(rows.first[7, 2]).to eq([ action_head, subject_head ])
      row = rows.find { |r| r[2] == "settings.changed" }
      expect(row[3]).to eq("Tenant")
      expect(row[7, 2]).to eq([ action_label, subject_label ]) if action_label
      expect(row[7, 2]).to all(be_present)
    end
  end

  it "a un libellé serveur pour chaque action et chaque type d'objet du catalogue, celui de l'écran Journal" do
    %w[fr de en].each do |locale|
      screen = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "audit", "labels")
      I18n.with_locale(locale) do
        missing_actions = catalog["actions"].reject { |a| I18n.exists?("audit_events.actions.#{a.tr('.', '_')}") }
        missing_subjects = catalog["subject_types"].reject { |s| I18n.exists?("audit_events.subjects.#{s.underscore}") }
        expect([ locale, missing_actions, missing_subjects ]).to eq([ locale, [], [] ])
        different = catalog["actions"].reject { |a| I18n.t("audit_events.actions.#{a.tr('.', '_')}") == screen[a.tr(".", "_")] }
        expect([ locale, different ]).to eq([ locale, [] ])
      end
    end
  end
end
