# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-21, V2-22. Lot du 11/12, item 16 (Axionyx 09h54/09h55, revue de code 08:52) : un onglet de l'assistant
# resté ouvert, cliqué APRÈS la remise des codes (Arc Seuil a pris le port), recevait un 404 (aucune route Rails
# /install). Désormais : « déjà affichées » (textes de l'assistant), 410, lien vers la connexion, aucune donnée, ni
# session ni CSRF ; route active SEULEMENT si l'assistant a posé /config/installed.
RSpec.describe "Assistant d'installation : onglet resté ouvert après la remise", type: :request do
  let(:config_dir) { Dir.mktmpdir }
  let(:texts) { YAML.safe_load_file(Rails.root.join("lib/seuil/installer/locales.yml")) }

  around do |example|
    saved = ENV.fetch("SEUIL_CONFIG_DIR", nil)
    example.run
  ensure
    ENV["SEUIL_CONFIG_DIR"] = saved
  end

  before { ENV["SEUIL_CONFIG_DIR"] = config_dir }


  def install!(lang = nil) = File.write(File.join(config_dir, "installed"), [ "2026-12-11T08:00:00Z", lang ].compact.join(" "))

  def expect_gone(lang)
    expect(response).to have_http_status(:gone)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Set-Cookie"]).to be_nil # aucune session
    body = response.body
    expect(body).to include(%(<html lang="#{lang}">), ERB::Util.html_escape(texts.dig(lang, "done", "gone")), %(<a href="/app">))
    # Aucune donnée : la page n'est faite que de ces trois textes (titre, phrase, lien) et de balises.
    words = Nokogiri::HTML(body).at("main").children.map { |node| node.text.split.join(" ") }.reject(&:empty?).join(" ")
    expect(words).to eq(%w[heading gone open].map { |key| texts.dig(lang, "done", key) }.join(" "))
  end

  it "GET et POST de /install/done, sans CSRF ni session : « déjà affichées », 410, langue du marqueur" do
    install!("de")
    get "/install/done"
    expect_gone("de")
    post "/install/done", params: { csrf: "x", reveal: "0" * 32 }
    expect_gone("de")
    post "/install"
    expect_gone("de")
  end

  it "marqueur sans langue : langue du navigateur (FR, DE, EN), repli FR" do
    install!
    { "en-US,en;q=0.9" => "en", "de-CH" => "de", "fr" => "fr", "it" => "fr" }.each do |header, lang|
      get "/install/progress", headers: { "Accept-Language" => header }
      expect_gone(lang)
    end
  end

  it "sans /config/installed (instance jamais passée par l'assistant) ou sans SEUIL_CONFIG_DIR : 404 inchangé" do
    get "/install/done"
    expect(response).to have_http_status(:not_found)
    ENV["SEUIL_CONFIG_DIR"] = nil
    post "/install/done"
    expect(response).to have_http_status(:not_found)
  end
end
