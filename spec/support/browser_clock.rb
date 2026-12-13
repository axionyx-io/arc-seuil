# frozen_string_literal: true

# Horloge du navigateur alignée sur celle du serveur (passe WebKit de répétition du 28/11) : un exemple qui déplace
# l'heure du serveur (:midday, travel_to) et dont la PAGE compare une échéance servie à son propre Date.now() doit
# déplacer aussi l'horloge de la page, sinon il dépend de l'heure réelle du banc. Exemple : la copie hors ligne de la
# liste d'urgence échoit à min(génération + 8 h, fin de journée du site) ; générée à 12 h « serveur », elle était
# effacée par la page dès 20 h réelles (Zurich). L'horloge de la page part de l'heure du serveur et avance ensuite
# normalement ; à appeler avant la première visite (un second appel recale l'horloge déjà installée).
module BrowserClockHelpers
  # `skew` : décalage voulu de l'horloge du poste par rapport au serveur (poste en avance : positif).
  def browser_clock_at_server_time!(skew: 0)
    page.driver.with_playwright_page do |playwright|
      if playwright.instance_variable_get(:@seuil_clock_installed)
        playwright.clock.set_system_time(Time.current + skew)
      else
        playwright.clock.install(time: Time.current + skew)
        playwright.instance_variable_set(:@seuil_clock_installed, true)
      end
    end
  end

  # Avance l'horloge de la page (minuteries échues déclenchées), sans toucher à celle du serveur.
  def browser_clock_forward!(duration)
    page.driver.with_playwright_page { |playwright| playwright.clock.fast_forward((duration.to_f * 1000).to_i) }
  end

  def browser_now = Time.zone.at(page.driver.with_playwright_page { |playwright| playwright.evaluate("() => Date.now()") } / 1000.0)
end

RSpec.configure { |config| config.include BrowserClockHelpers, type: :system }
