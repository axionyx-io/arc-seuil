# frozen_string_literal: true

# Tests système (parcours kiosque, connexion) : Capybara pilote Chromium via Playwright (CDC §8.1).
# Les images Docker `dev` et `test` embarquent le navigateur (étape `browser` du Dockerfile) ; hors de ces
# images (Ruby installé à la main), les specs système sont ignorées avec un message explicite.
require "capybara/rspec"
require "capybara/playwright"

Capybara.register_driver(:playwright) do |app|
  Capybara::Playwright::Driver.new(
    app,
    browser_type: :chromium,
    headless: true,
    playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright")
  )
end

# Émulation iPad (plan du lot 1 §1.3, recette) : iPadOS 17, écran tactile, densité 2, paysage 1024×768 et
# portrait 820×1180. Le moteur reste Chromium : ce n'est pas Safari, la démonstration sur iPad réel le complète.
IPAD_USER_AGENT = "Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) " \
                  "Version/17.5 Mobile/15E148 Safari/604.1"
{ ipad_landscape: { width: 1024, height: 768 }, ipad_portrait: { width: 820, height: 1180 } }.each do |name, viewport|
  Capybara.register_driver(name) do |app|
    Capybara::Playwright::Driver.new(
      app,
      browser_type: :chromium,
      headless: true,
      playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
      viewport: viewport, screen: viewport, userAgent: IPAD_USER_AGENT, hasTouch: true, isMobile: true,
      deviceScaleFactor: 2, locale: "fr-CH", timezoneId: "Europe/Zurich"
    )
  end
end

# Téléphone (back-office responsive, CDC §7.5 ; captures de l'interface) : 390×844, tactile, densité 2.
IPHONE_USER_AGENT = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) " \
                    "Version/17.5 Mobile/15E148 Safari/604.1"
Capybara.register_driver(:mobile) do |app|
  Capybara::Playwright::Driver.new(
    app,
    browser_type: :chromium,
    headless: true,
    playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
    viewport: { width: 390, height: 844 }, screen: { width: 390, height: 844 }, userAgent: IPHONE_USER_AGENT, hasTouch: true,
    isMobile: true, deviceScaleFactor: 2, locale: "fr-CH", timezoneId: "Europe/Zurich"
  )
end

# Poste en ANGLAIS (États-Unis) sur une interface en français : les
# contrôles natifs (fichier, date, heure) parleraient la langue et le format du navigateur (« Choose File »,
# « mm/dd/yyyy », « 07:00 PM ») ; l'interface doit garder les siens (la spec choisit « Français » à la connexion).
Capybara.register_driver(:playwright_en_us) do |app|
  Capybara::Playwright::Driver.new(
    app,
    browser_type: :chromium,
    headless: true,
    playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
    viewport: { width: 1280, height: 900 }, locale: "en-US", timezoneId: "Europe/Zurich"
  )
end

# Tablette en portrait, largeur de la recette visuelle (768 px) : back-office à cette largeur.
Capybara.register_driver(:tablet_portrait_768) do |app|
  Capybara::Playwright::Driver.new(
    app,
    browser_type: :chromium,
    headless: true,
    playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
    viewport: { width: 768, height: 1024 }, screen: { width: 768, height: 1024 }, userAgent: IPAD_USER_AGENT, hasTouch: true,
    isMobile: true, deviceScaleFactor: 2, locale: "fr-CH", timezoneId: "Europe/Zurich"
  )
end

# Safari (passe WebKit, GO d'Axionyx du 28/11 12h55) : la borne tourne sur Safari iPad. Moteur WebKit de Playwright,
# iPad paysage 1024×768 et portrait 768×1024 (tactile, densité 2), et poste de bureau 1280×800. Ces pilotes ne servent
# qu'aux exemples `:webkit` (spec/system/webkit), lancés dans l'image avec WebKit (bin/webkit-pass) ; ailleurs, ils sont
# exclus en le disant (spec/support/webkit_pass.rb). Caméra autorisée sur l'iPad (comme sur la borne installée) : WebKit
# fournit alors sa caméra factice ; le dialogue d'autorisation d'iPadOS se vérifie sur la tablette de démonstration.
# SEUIL_WEBKIT_PASS_ENGINE=chromium rejoue la même passe dans Chromium (mêmes tailles, mêmes gestes), pour comparer les
# captures et dire si un écart est propre à WebKit ; jamais utilisé par bin/ci.
WEBKIT_PASS_ENGINE = ENV.fetch("SEUIL_WEBKIT_PASS_ENGINE", "webkit").to_sym
WEBKIT_DRIVERS = { ipad_webkit_landscape: { width: 1024, height: 768 }, ipad_webkit_portrait: { width: 768, height: 1024 } }.freeze
WEBKIT_DRIVERS.each do |name, viewport|
  Capybara.register_driver(name) do |app|
    Capybara::Playwright::Driver.new(
      app,
      browser_type: WEBKIT_PASS_ENGINE,
      headless: true,
      playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
      args: WEBKIT_PASS_ENGINE == :chromium ? %w[--use-fake-device-for-media-stream --use-fake-ui-for-media-stream] : [],
      viewport: viewport, screen: viewport, userAgent: IPAD_USER_AGENT, hasTouch: true, isMobile: true, permissions: %w[camera],
      deviceScaleFactor: 2, locale: "fr-CH", timezoneId: "Europe/Zurich"
    )
  end
end
Capybara.register_driver(:webkit_desktop) do |app|
  Capybara::Playwright::Driver.new(
    app,
    browser_type: :webkit,
    headless: true,
    playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
    viewport: { width: 1280, height: 800 }, locale: "fr-CH", timezoneId: "Europe/Zurich"
  )
end
# Firefox de bureau (exemples `:firefox`, spec/support/firefox_pass.rb ; Axionyx 07/12 07h45) : même poste que
# :webkit_desktop.
Capybara.register_driver(:firefox_desktop) do |app|
  Capybara::Playwright::Driver.new(
    app,
    browser_type: :firefox,
    headless: true,
    playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
    viewport: { width: 1280, height: 800 }, locale: "fr-CH", timezoneId: "Europe/Zurich"
  )
end

# Firefox en iPad paysage, au toucher (réel de la revue de code du 12/12 sur a24b51ec, banc gestes2.js : hasTouch, sans isMobile que
# Firefox ne connaît pas) : champs du kiosque au clavier (spec/system/firefox/field_reveal_keyboard_firefox_spec.rb).
Capybara.register_driver(:ipad_firefox_landscape) do |app|
  Capybara::Playwright::Driver.new(
    app,
    browser_type: :firefox,
    headless: true,
    playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
    viewport: { width: 1024, height: 768 }, hasTouch: true, locale: "fr-CH", timezoneId: "Europe/Zurich"
  )
end

Capybara.default_max_wait_time = 10
Capybara.server = :puma, { Silent: true }
Capybara.server_host = "127.0.0.1"
Capybara.javascript_driver = :playwright

PLAYWRIGHT_AVAILABLE = ENV["PLAYWRIGHT_BROWSERS_PATH"].present? && Dir.exist?(ENV["PLAYWRIGHT_BROWSERS_PATH"])

RSpec.configure do |config|
  config.before(:each, type: :system) do
    skip "Navigateur Playwright absent (hors image test)" unless PLAYWRIGHT_AVAILABLE
    driven_by :playwright
  end
end

# Caméra simulée (KIO-11) : Chromium fournit un flux vidéo de test et accorde l'accès sans boîte de dialogue ; iPad
# paysage (:ipad_camera, alias :ipad_landscape_camera) et portrait (:ipad_portrait_camera, parcours iPad du lot 4). Une
# caméra réelle et le consentement d'iPadOS se vérifient sur la tablette de démonstration.
{ ipad_camera: { width: 1024, height: 768 }, ipad_landscape_camera: { width: 1024, height: 768 },
  ipad_portrait_camera: { width: 820, height: 1180 } }.each do |name, viewport|
  Capybara.register_driver(name) do |app|
    Capybara::Playwright::Driver.new(
      app,
      browser_type: :chromium,
      headless: true,
      playwright_cli_executable_path: ENV.fetch("PLAYWRIGHT_CLI", "npx playwright"),
      args: %w[--use-fake-device-for-media-stream --use-fake-ui-for-media-stream],
      permissions: %w[camera],
      viewport: viewport, screen: viewport, userAgent: IPAD_USER_AGENT, hasTouch: true,
      isMobile: true, deviceScaleFactor: 2, locale: "fr-CH", timezoneId: "Europe/Zurich"
    )
  end
end
