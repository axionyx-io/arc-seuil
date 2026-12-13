# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-07, CDC §7.5 (docs/developpement.md : « CSP sans script ni style en ligne hors développement »).
# Retombée de la fusion du lot C (CI e9572e82, sso_spec:72) : le script qui pose le thème avant l'affichage
# était EN LIGNE dans les gabarits. Garde : aucune vue ni gabarit n'écrit de <script> sans src
# (ni javascript_tag) ; chaque page rendue n'a que des scripts de notre origine ; le thème est posé par
# /app-theme-boot.js, chargé BLOQUANT dans le <head> avant la feuille de style (aucun éclair de thème).
RSpec.describe "Aucun script en ligne (CSP)", :roles do
  let(:acme) { create(:tenant, :acme) }

  it "aucune vue ni gabarit n'écrit de script en ligne" do
    offenders = Dir[Rails.root.join("app/views/**/*.erb")].flat_map do |file|
      source = File.read(file)
      inline = source.scan(/<script\b(?![^>]*\bsrc=)[^>]*>/).map { |tag| "#{tag} (#{File.basename(file)})" }
      inline + (source.include?("javascript_tag") ? [ "javascript_tag (#{File.basename(file)})" ] : [])
    end
    expect(offenders).to eq([])
  end

  def scripts_of(body) = Nokogiri::HTML(body).css("script").map { |s| [ s["src"].to_s, s.text.strip, s["defer"], s["async"] ] }

  it "chaque page rendue (connexion, back-office, lien visiteur, aperçu du pass) n'a que des scripts de notre origine" do
    map_groups!(acme)
    site = create(:site, name: "Siège", tenants: [ acme ])
    visit_record = with_tenant(acme) { create(:visit, site: site) }
    _, token = with_tenant(acme) { VisitLink.issue!(visit: visit_record, purpose: "sign") }
    pages = {}
    get "/app/session/new"
    pages["connexion"] = response.body
    get "/visit/#{token}"
    pages["lien visiteur"] = response.body
    sign_in("b.keller")
    get "/app"
    pages["back-office"] = response.body
    pages.each do |name, body|
      scripts = scripts_of(body)
      expect(scripts.map { |src, inline, _, _| [ src.start_with?("/"), inline ] }).to all(eq([ true, "" ])), name
    end
    # Thème posé avant l'affichage : script bloquant (ni defer ni async), avant la feuille de style, dans le <head>.
    %w[connexion back-office lien\ visiteur].each do |name|
      head = Nokogiri::HTML(pages[name]).at_css("head")
      boot = head.at_css("script[src='/app-theme-boot.js']")
      expect(boot).to be_present, name
      expect([ boot["defer"], boot["async"] ]).to eq([ nil, nil ])
      stylesheet = head.at_css("link[rel=stylesheet]")
      expect(boot.line).to be <= stylesheet.line if stylesheet
    end
  end

  it "sert /app-theme-boot.js depuis notre origine, avec le code qui pose le thème retenu" do
    get "/app-theme-boot.js"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('localStorage.getItem("seuil.theme")', "document.documentElement.dataset.theme")
  end
end
