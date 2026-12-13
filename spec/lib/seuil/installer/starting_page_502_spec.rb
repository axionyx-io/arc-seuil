# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/seuil/installer/gate")

# Exigences couvertes : V2-21, V2-22 ; lot du 11/12, item 10 : page « Arc Seuil démarre » en 502.
# Deux serveurs la rendent : la PORTE (lib/seuil/installer/gate.rb, nos fichiers, 503) pendant l'installation et les
# migrations, avec Permissions-Policy, Cache-Control: no-store, X-Frame-Options: DENY et frame-ancestors 'none' ; et
# THRUSTER (BAD_GATEWAY_PAGE, 502) dans les seules fenêtres où rien n'écoute derrière lui (démarrage de la porte, puis
# entre la porte et Puma). Mesuré (11/12, Thruster 0.1.27) : la 502 n'a que Content-Type, Vary, X-Cache, X-Request-Id,
# Date, Content-Length ; Thruster n'offre aucune variable d'en-tête de réponse. Raison écrite
# (docs/installation-assistant.md, « Sécurité de l'assistant ») ; cette spec garde les faits sur lesquels elle repose.
RSpec.describe "Page « Arc Seuil démarre » : en-têtes posés là où la page vient de nos fichiers", type: :task do
  it "porte (nos fichiers) : Permissions-Policy, Cache-Control: no-store, X-Frame-Options et frame-ancestors" do
    headers = Seuil::Installer::Gate.allocate.send(:headers, "text/html; charset=utf-8")
    expect(headers).to include("cache-control" => "no-store", "x-frame-options" => "DENY",
                               "permissions-policy" => Seuil::Installer::Headers::PERMISSIONS_POLICY)
    expect(headers.fetch("content-security-policy")).to include("frame-ancestors 'none'")
  end

  it "Thruster 0.1.27 : aucune variable d'en-tête de réponse (une montée de version doit rouvrir la question)" do
    spec = Gem::Specification.find_by_name("thruster")
    expect(spec.version.to_s).to eq("0.1.27")
    variables = File.read(File.join(spec.gem_dir, "README.md")).scan(/^\| `([A-Z_]+)`/).flatten
    expect(variables).to include("BAD_GATEWAY_PAGE", "TARGET_PORT")
    expect(variables.grep(/HEADER/)).to eq([ "FORWARD_HEADERS" ]) # transmet X-Forwarded-* au serveur ; rien vers le client
  end

  it "page de Thruster : rien à cliquer ni à exécuter (cadre sans prise), rechargement seul, dans les trois langues" do
    pages = Seuil::Installer::Gate::STARTING.values + [ Seuil::Installer::Gate::STARTING_ALL ]
    pages.each do |page|
      expect(page).not_to match(/<(a|form|input|button|select|textarea|script|iframe|object|embed|link|style)\b/i)
      expect(page).not_to match(/\son[a-z]+=/i)
      expect(page).to include('<meta http-equiv="refresh" content="5; url=/">')
    end
  end
end
