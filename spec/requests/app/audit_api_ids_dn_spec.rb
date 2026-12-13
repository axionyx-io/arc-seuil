# frozen_string_literal: true

require "rails_helper"
require "csv"

# Exigences couvertes : ADM-10, SECU-06, RGPD-02. G5 finale d'Axionyx du 28/11 (22h49) : (7) la réponse JSON du Journal
# renvoyait « role_id » : <id séquentiel> (l'écran le nommait) ; (8) l'export CSV écrivait le groupe de l'annuaire en DN
# LDAP brut. L'API ne rend plus aucun entier « *_id » (rôle nommé, autre id omis) ; l'export nomme le groupe (premier
# RDN), comme l'écran. Le journal stocké, scellé, reste inchangé.
RSpec.describe "Journal d'audit : ni id séquentiel dans l'API, ni DN brut dans l'export (ADM-10)", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:dn) { "cn=Seuil-Hosts,ou=groups-demo,dc=acme,dc=example" }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      host = Role.built_in.find_by!(key: "host")
      Seuil::Audit.record("role.granted", actor: "directory", subject: acme, after: { "role_id" => host.id, "group" => dn })
      Seuil::Audit.record("role.revoked", actor: "sso", subject: acme, before: { "role_id" => host.id, "group" => "cn=Accueil\\2C Lausanne,ou=g,dc=acme,dc=example" })
      Seuil::Audit.record("settings.changed", actor: "b.keller", subject: acme, after: { "check_in_id" => 42, "nested" => { "user_id" => 7 } })
    end
  end

  def integer_ids(node)
    case node
    when Hash then node.flat_map { |k, v| k.to_s.end_with?("_id") && v.is_a?(Integer) ? [ k ] : integer_ids(v) }
    when Array then node.flat_map { |v| integer_ids(v) }
    else []
    end
  end

  it "la réponse JSON ne contient aucun entier *_id : le rôle est nommé, tout autre id est omis" do
    sign_in("b.keller")
    get "/app/audit_events", as: :json
    events = response.parsed_body["events"]
    expect(integer_ids(events)).to eq([])
    granted = events.find { |e| e["action"] == "role.granted" && e["actor"] == "directory" && e.dig("after", "group") == dn }
    expect(granted["after"]).to eq("role_id" => "Hôte", "group" => dn)
    expect(events.find { |e| e["action"] == "settings.changed" }["after"]).to eq("nested" => {})
    expect(with_tenant(acme) { AuditEvent.where(action: "role.granted", actor_label: "directory").last.after_data["role_id"] }).to be_a(Integer) # stocké inchangé
  end

  it "l'export CSV nomme le groupe de l'annuaire (premier RDN), jamais le DN brut, en fr, de, en" do
    sign_in("b.keller")
    %w[fr de en].each do |locale|
      get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601, locale: locale }
      text = response.body
      expect(text).not_to match(/\b(cn|ou|dc)=/i)
      expect(text).to include("Seuil-Hosts", "Accueil, Lausanne")
      expect(text).not_to match(/Rôle : \d|Rolle: \d|Role: \d/)
    end
  end
end
