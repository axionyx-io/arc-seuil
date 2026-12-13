# frozen_string_literal: true

require Rails.root.join("lib/seuil/installer/gate").to_s

# Lot du 11/12, item 16 (Axionyx 09h54/09h55, revue de code 08:52) : /install et /install/* une fois l'installation finie.
# L'assistant (service installer, derrière la porte) ne répond plus dès qu'Arc Seuil a pris le port ; un onglet resté
# ouvert sur l'assistant (2e affichage du bouton, page de fin) recevait un 404. Il reçoit désormais la phrase de
# l'assistant « les informations de l'administrateur ont déjà été affichées » (FR, DE, EN, mêmes textes,
# lib/seuil/installer/locales.yml), statut 410, un lien vers la connexion ; AUCUNE donnée, ni session ni CSRF (GET et
# POST identiques, rien n'est lu du corps). Route active seulement si le marqueur de l'assistant existe
# (SEUIL_CONFIG_DIR/installed, config/routes.rb) : ailleurs (développement, Cloud, instance installée sans
# l'assistant), 404 inchangé.
class InstallHandedOverController < ActionController::Base
  TEXTS = YAML.safe_load_file(Rails.root.join("lib/seuil/installer/locales.yml")).freeze

  skip_forgery_protection
  before_action { request.session_options[:skip] = true }

  def self.installed?
    dir = ENV["SEUIL_CONFIG_DIR"].presence
    dir.present? && File.exist?(File.join(dir, "installed"))
  end

  def show
    lang = Seuil::Installer::Gate.marker_lang(File.join(ENV.fetch("SEUIL_CONFIG_DIR"), "installed")) ||
           Seuil::Installer::Gate.accept_language(request.headers["Accept-Language"])
    texts = TEXTS.fetch(lang)
    response.headers["Cache-Control"] = "no-store"
    render html: page(lang, texts), status: :gone, layout: false
  end

  private

  def page(lang, texts)
    h = ->(key) { ERB::Util.html_escape(texts.dig("done", key)) }
    <<~HTML.html_safe # rubocop:disable Rails/OutputSafety -- constantes de locales.yml, échappées une à une
      <!DOCTYPE html><html lang="#{lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
      <title>Arc Seuil</title></head><body><main><h1>#{h.('heading')}</h1>
      <p>#{h.('gone')}</p><p><a href="/app">#{h.('open')}</a></p></main></body></html>
    HTML
  end
end
