# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-01, INT-10, ADM-13.
# (relecture du guide du 29/11, p. 95) : sur la démonstration, l'écran Intégrations disait de
# l'annuaire LDAP « Système réel configuré ». Règle du projet : jamais « réel » pour une démonstration (ses entités sont
# fictives et son annuaire est un LDAP de test). Sur l'instance de démonstration (SEUIL_DEMO_MODE=1), l'annuaire relié
# s'affiche « Annuaire de démonstration (LDAP de test) », traduit en FR, DE et EN ; hors démonstration, rien ne change.
RSpec.describe "Écran Intégrations : annuaire de la démonstration, jamais « réel »", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:modes) do
    %w[fr de en].index_with { |code| JSON.parse(Rails.root.join("app/frontend/locales/#{code}.json").read).dig("app", "integrations", "modes") }
  end

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    sign_in("b.keller") # connexion par l'annuaire factice, AVANT de régler l'annuaire LDAP affiché
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :directory).and_return("ldap")
  end

  def directory_row
    get "/app/admin/integrations", as: :json
    response.parsed_body["integrations"].find { |row| row["domain"] == "directory" }
  end

  it "hors démonstration : l'annuaire LDAP reste « réel »" do
    expect(directory_row).to include("adapter" => "ldap", "mode" => "real")
  end

  it "sur la démonstration : « Annuaire de démonstration (LDAP de test) », jamais « réel », en FR, DE et EN" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    row = directory_row
    expect(row).to include("adapter" => "ldap", "mode" => "demo_directory")
    expect(response.parsed_body["integrations"].pluck("mode")).not_to include("unknown")
    expect(modes["fr"]["demo_directory"]).to eq("Annuaire de démonstration (LDAP de test)")
    expect(modes["de"]["demo_directory"]).to eq("Demo-Verzeichnis (Test-LDAP)")
    expect(modes["en"]["demo_directory"]).to eq("Demo directory (test LDAP)")
    modes.each_value { |labels| expect(labels["demo_directory"]).not_to match(/réel|echt|real/i) }
  end
end
