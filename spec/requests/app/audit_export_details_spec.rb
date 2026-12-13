# frozen_string_literal: true

require "rails_helper"
require "csv"

# Exigences couvertes : ADM-10, SECU-06, RGPD-02 (export CSV du journal). Cadre d'Axionyx du 28/11 (« écran ET
# export ») : l'export donnait « avant » et « après » en JSON brut (codes, dates ISO) et un acteur vide. Les colonnes
# Date, Compte, Avant et Après sont écrites comme l'écran Journal, dans la langue de l'export, avec les libellés des
# locales de l'écran (source unique) ; les colonnes Action et Objet gardent leur code, libellés en fin de ligne.
RSpec.describe "Journal d'audit : export CSV libellé comme l'écran (ADM-10)", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      Seuil::Audit.record("check_in.arrived", actor: "b.keller", after: { "origin" => "desk", "announced" => false, "policy" => "paper" })
      Seuil::Audit.record("purge.executed", actor: "retention", after: { "kiosk_remote_sessions" => 0, "invitations" => 2, "cutoff" => "2025-11-28" })
      Seuil::Audit.record("evacuation.ended", actor: "b.keller", after: { "drill" => true, "report" => { "people" => 1, "missing" => 1, "points" => {} } })
      Seuil::Audit.record("wifi.failed", actor: nil, after: { "reason" => "Error" })
    end
  end

  def export(locale)
    get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601, locale: locale }
    body = response.body.delete_prefix("﻿")
    CSV.parse(body, col_sep: body.lines.first.include?(";") ? ";" : ",")
  end

  def row(rows, action) = rows.find { |r| r[2] == action }

  it "écrit avant, après, compte et date comme l'écran, en français" do
    sign_in("b.keller")
    rows = export("fr")
    expect(row(rows, "check_in.arrived")[5]).to include("Origine : Accueil", "Annoncé : non", "Règlement : Signé sur papier")
    expect(row(rows, "purge.executed")[5]).to include("Sessions de borne sur téléphone : 0", "Invitations Outlook : 2", "Date limite : 28 nov. 2025")
    expect(row(rows, "purge.executed")[1]).to eq("Conservation des données")
    expect(row(rows, "evacuation.ended")[5]).to include("Exercice : oui", "Personnes : 1", "Manquants : 1", "Points de rassemblement : —")
    expect(row(rows, "wifi.failed")[1]).to eq("Système")
    expect(row(rows, "wifi.failed")[5]).to eq("Motif : Erreur du connecteur")
    labelled = rows.drop(1).flat_map { |r| [ r[0], r[1], r[4], r[5] ] }.compact.join(" | ")
    expect(labelled).not_to match(/[{}"]|\b(paper|desk|kiosk_remote_sessions|cutoff|people|retention|Error)\b|\d{4}-\d{2}-\d{2}/)
  end

  it "en allemand : libellés allemands, pas d'espace avant les deux-points, date au format allemand" do
    sign_in("b.keller")
    rows = export("de")
    expect(row(rows, "check_in.arrived")[5]).to include("Regelwerk: Auf Papier unterschrieben")
    expect(row(rows, "purge.executed")[5]).to include("Kiosk-Sitzungen auf dem Telefon: 0", "Stichtag: 28. Nov. 2025")
    expect(row(rows, "evacuation.ended")[5]).to include("Personen: 1", "Sammelplätze: —")
    expect(row(rows, "wifi.failed")[1]).to eq("System")
    expect(rows.drop(1).map(&:first)).to all(match(/\A\d{2}\.\d{2}\.\d{4} \d{2}:\d{2}:\d{2}\z/))
    expect(rows.drop(1).flat_map { |r| [ r[4], r[5] ] }.compact.join(" | ")).not_to match(/ :|\d{4}-\d{2}-\d{2}|[{}"]/)
  end

  it "ajoute en dernière colonne l'horodatage ISO 8601 avec le décalage, pour les outils et l'auditeur" do
    sign_in("b.keller")
    { "fr" => "Horodatage (ISO 8601)", "de" => "Zeitstempel (ISO 8601)", "en" => "Timestamp (ISO 8601)" }.each do |locale, head|
      rows = export(locale)
      expect(rows.first.last).to eq(head)
      expect(rows.drop(1).map(&:last)).to all(match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}\z/))
    end
  end
end
