# frozen_string_literal: true

require "rails_helper"
require "csv"

# Exigences couvertes : ADM-10, SECU-06. Garde systémique du Journal : valeurs
# brutes relevées par bin/audit-values-check sur la suite complète — clés propres à l'entité (rôle personnalisé,
# demande de document, point de rassemblement d'un pointage, tâche « t0 »), éléments de tableaux (permissions, droits
# d'un jeton, évènements d'un webhook), classe d'exception et statut HTTP construit. Écran (value_names, libellés par la
# clé du tableau) ET export CSV (AuditDetailsText, même source) les nomment ; jamais la clé ni le code.
# Heure FIXÉE : l'export demande « hier → aujourd'hui » en date UTC ; entre 00 h et 01 h à Zurich, les
# événements tombaient au lendemain du fuseau du site (CI d'assemblage d4fd8d94). :midday fige l'horloge comme :frozen_clock.
RSpec.describe "Journal d'audit : clés de l'entité et codes construits nommés (ADM-10)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ], assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking nord", "de" => "Parkplatz Nord" } } ]) }

  let(:raw) { /accueil_etendu|Documents ?: assurance|parking|\bt0\b|roles\.manage|visits\.read_own|visit\.created|check_in\.arrived|http_502|ArgumentError|\bread\b|\bwrite\b/ }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      role = create(:role, tenant: acme, key: "accueil_etendu", name_i18n: { "fr" => "Accueil étendu", "de" => "Erweiterter Empfang", "en" => "Extended desk" })
      type = create(:visitor_type, document_requests: [ { "key" => "assurance", "label_i18n" => { "fr" => "Attestation d'assurance", "de" => "Versicherungsnachweis" }, "required" => true } ])
      visit = create(:visit, visitor_type: type, site: site)
      create(:task, visit: visit, label_i18n: { "fr" => "Casque obligatoire", "de" => "Helmpflicht" })
      Seuil::Audit.record("role.created", actor: "b.keller", subject: acme, after: { "role" => role.key, "permissions" => [ "roles.manage", "visits.read_own" ] })
      Seuil::Audit.record("role.granted", actor: "directory", subject: acme, after: { "role_id" => role.id, "group" => "cn=X,dc=acme,dc=example" })
      Seuil::Audit.record("questionnaire.submitted", actor: "b.keller", subject: visit, after: { "answers" => 1, "documents" => [ "assurance" ] })
      Seuil::Audit.record("task.confirmed", actor: "b.keller", subject: visit, after: { "task" => "t0", "via" => "desk" })
      Seuil::Audit.record("roll_call.marked", actor: "b.keller", subject: site, after: { "point" => "parking" })
      Seuil::Audit.record("api_token.issued", actor: "b.keller", subject: acme, after: { "scopes" => [ "read", "write" ] })
      Seuil::Audit.record("webhook.created", actor: "b.keller", subject: acme, after: { "events" => [ "visit.created", "check_in.arrived" ] })
      Seuil::Audit.record("webhook.failed", actor: nil, subject: acme, after: { "reason" => "http_502" })
      Seuil::Audit.record("badge.failed", actor: nil, subject: acme, after: { "error" => "ArgumentError" })
    end
  end


  def export(locale)
    get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601, locale: locale }
    body = response.body.delete_prefix("﻿")
    CSV.parse(body, col_sep: body.lines.first.include?(";") ? ";" : ",")
  end

  it "l'écran reçoit les noms des clés de l'entité (value_names)" do
    sign_in("b.keller")
    get "/app/audit_events", as: :json
    events = response.parsed_body["events"].index_by { |e| e["action"] }
    expect(events.dig("role.created", "value_names", "role")).to eq("accueil_etendu" => "Accueil étendu")
    expect(events.dig("questionnaire.submitted", "value_names", "documents")).to eq("assurance" => "Attestation d'assurance")
    expect(events.dig("task.confirmed", "value_names", "task")).to eq("t0" => "Casque obligatoire")
    expect(events.dig("roll_call.marked", "value_names", "point")).to eq("parking" => "Parking nord")
  end

  it "l'export écrit les noms et libellés, jamais la clé ni le code (fr)" do
    sign_in("b.keller")
    all = export("fr").drop(1).map { |r| r[5] }.join(" | ")
    expect(all).to include("Rôle : Accueil étendu · Permissions : Gérer les rôles", "Documents : Attestation d'assurance",
                           "Tâche : Casque obligatoire", "Parking nord", "lecture, écriture", "Visite créée", "Erreur HTTP 502",
                           "Erreur technique", "Rôle : Accueil étendu · Groupe")
    expect(all).not_to match(raw)
    expect(all).not_to match(/Rôle : \d/) # jamais l'id séquentiel d'un rôle (role_id)
  end

  it "l'export allemand aussi" do
    sign_in("b.keller")
    all = export("de").drop(1).map { |r| r[5] }.join(" | ")
    expect(all).to include("Parkplatz Nord", "HTTP-Fehler 502", "Versicherungsnachweis", "Helmpflicht", "Erweiterter Empfang")
    expect(all).not_to match(raw)
  end
end
