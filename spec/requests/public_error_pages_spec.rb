# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-02, KIO-15, §10.1-07 (audit neutre du 26/11, langues : les pages 404 et 422 étaient les pages
# anglaises par défaut de Rails, « If you're the application owner check the logs »). Chaque page d'erreur publique
# parle FR, DE et EN, sans texte destiné au développeur. (En test, Rails montre sa page de diagnostic à la place :
# la page servie en production est relue ici telle quelle.)
RSpec.describe "Pages d'erreur publiques en FR, DE et EN" do
  let(:pages) { %w[400 404 406-unsupported-browser 410 422 500] }

  it "écrit chaque page d'erreur en français, allemand et anglais, page déclarée en français" do
    pages.each do |name|
      html = Rails.root.join("public/#{name}.html").read
      expect(html).to include('<html lang="fr">', 'lang="de"', 'lang="en"', "<h1"), name
      expect(html).not_to include("application owner"), name
    end
    expect(Rails.root.join("public/404.html").read).to include("Page introuvable", "Seite nicht gefunden", "Page not found")
  end

  # Refonte visuelle du 27/11 (point 13, trou E de l'audit neutre) : style d'Arc Seuil (marque, carte, thème clair et
  # sombre) et un chemin de retour sur chaque page ; une page pour le visiteur (lien expiré, navigateur) le renvoie vers
  # son hôte ou l'accueil, jamais vers la connexion du personnel.
  it "habille chaque page d'erreur dans le style d'Arc Seuil, avec un chemin de retour" do
    back = { "400" => "/", "403" => "/", "404" => "/", "406-unsupported-browser" => "/", "410" => "/", "422" => "/",
             "429" => "/app/session/new", "500" => "/" }
    (%w[400 403 404 406-unsupported-browser 410 422 429 500]).each do |name|
      html = Nokogiri::HTML(Rails.root.join("public/#{name}.html").read)
      expect(html.at_css("body.seuil-error main.seuil-error__card")).to be_present, name
      expect(html.at_css(".seuil-error__brand")&.text).to include("Arc Seuil"), name
      # Feuille statique, aucun style en ligne.
      expect(html.css("style, link[rel=stylesheet]").map { |el| el["href"] || "<style>" }).to eq([ "/seuil-error.css" ]), name
      expect(html.css("[lang=de]").size).to be >= 1, name
      expect(html.css("[lang=en]").size).to be >= 1, name
      expect(html.at_css("a.seuil-error__back")&.[]("href")).to eq(back[name]), name
    end
    expect(Rails.root.join("public/429.html").read).to include("<span data-minutes>15</span>")
    expect(Rails.root.join("public/seuil-error.css").read).to include("prefers-color-scheme: dark", "@font-face", "/fonts/roboto-condensed-latin-400-normal.woff2")
  end

  # (ordre d'Axionyx du 28/11, lot C) : 406 et 410 n'avaient pas de lien de retour. TOUTE page statique
  # de public/ (erreur ou repli hors ligne) offre un lien, libellé en FR, DE et EN : personne ne reste sans issue.
  it "donne à chaque page statique de public/ un lien de retour libellé en FR, DE et EN" do
    targets = Rails.public_path.glob("*.html").to_h do |file|
      html = Nokogiri::HTML(file.read)
      link = html.at_css("a.seuil-error__back, a[data-testid='offline-retry']")
      [ file.basename.to_s, link && [ link["href"], link.text.split("·").size ] ]
    end
    expect(targets).to eq(
      "400.html" => [ "/", 3 ], "403.html" => [ "/", 3 ], "404.html" => [ "/", 3 ], "406-unsupported-browser.html" => [ "/", 3 ],
      "410.html" => [ "/", 3 ], "410-kiosque.html" => [ "/", 3 ], "422.html" => [ "/", 3 ], "429.html" => [ "/app/session/new", 3 ], "500.html" => [ "/", 3 ],
      "app-emergency-offline.html" => [ "/app/emergency", 3 ], "kiosk-offline.html" => [ "/kiosk", 3 ]
    )
  end

  # Le conseil au visiteur (navigateur à jour, hôte ou accueil) reste affiché AU-DESSUS du lien.
  it "garde le conseil au visiteur des pages 406 et 410 avant le lien de retour" do
    %w[406-unsupported-browser 410].each do |name|
      expect(Nokogiri::HTML(Rails.root.join("public/#{name}.html").read).at_css(".seuil-error__hint + a.seuil-error__back")).to be_present, name
    end
    expect(Rails.root.join("public/410.html").read).to include("Demandez un nouveau lien à votre hôte", "um einen neuen Link", "Ask your host for a new link")
  end
end
