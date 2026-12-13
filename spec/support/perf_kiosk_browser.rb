# frozen_string_literal: true

# Tablette iPad émulée pour la charge PERF-01 (Q-L3-14 : 4 navigateurs parmi les 20 kiosques) : une session Capybara
# Playwright à elle, qui rejoue le parcours « sans rendez-vous » en boucle (type, identité, hôte cherché, arrivée,
# récapitulatif, retour à l'accueil) et mesure dans la page chaque changement d'écran (PERF-02 : < 300 ms entre deux
# écrans ; l'arrivée, du choix de l'hôte au récapitulatif, attend le serveur et est mesurée à part). Sert aux specs :perf seulement.
class PerfKioskBrowser
  # Clic sur un bouton (sélecteur ou libellé) puis attente du changement d'écran (data-screen), ou d'un écran précis
  # (`target`), mesuré par performance.now() dans la page : le temps de pilotage de Playwright n'est pas compté.
  STEP_JS = <<~JS
    async ({ selector, text, goal }) => {
      const screen = () => document.querySelector('[data-screen]')?.dataset.screen;
      const before = screen();
      const target = selector
        ? document.querySelector(selector)
        : [...document.querySelectorAll('[data-testid=kiosk-screen] button')].find((b) => !b.disabled && b.textContent.trim().includes(text));
      if (!target) return { error: `bouton introuvable : ${selector || text} (écran ${before})` };
      const t0 = performance.now();
      target.click();
      while (goal ? screen() !== goal : screen() === before) {
        if (performance.now() - t0 > 15000) {
          const refused = performance.getEntriesByType('resource').filter((r) => r.responseStatus === 429).map((r) => new URL(r.name).pathname);
          return { error: `écran ${screen()} figé après ${selector || text} (429 : ${[...new Set(refused)].join(' ') || 'aucun'})` };
        }
        await new Promise((resolve) => requestAnimationFrame(resolve));
      }
      return { ms: performance.now() - t0, from: before, to: screen() };
    }
  JS

  attr_reader :transitions, :arrivals, :errors, :leaks, :first_paint_ms

  def initialize(session, tenant:, other_tenant:, host_query:, host_name:, label:)
    @session = session
    @tenant = tenant
    @other = other_tenant
    @host_query = host_query
    @host_name = host_name
    @label = label
    @transitions = []
    @arrivals = []
    @errors = []
    @leaks = []
  end

  def activate!(code)
    @session.visit("/kiosk")
    @session.fill_in("code", with: code)
    @session.click_button("Activer")
    @session.find("[data-testid='action-choice']", wait: 20)
    # Premier affichage de l'écran d'accueil, appareil activé (PERF-02 : < 2 s).
    @session.visit("/kiosk")
    @session.find("[data-testid='action-choice']", wait: 20)
    @first_paint_ms = evaluate("() => performance.getEntriesByName('first-contentful-paint')[0]?.startTime ?? null")
  end

  # Un parcours complet ; `on_arrival` reçoit (nom du visiteur, instant du clic sur l'hôte) pour la mesure PERF-04.
  def journey!(number, on_arrival: nil)
    name = "#{@label}-#{number}"
    step(selector: "[data-action=unannounced]")
    step(selector: "[data-type=visitor]")
    @session.fill_in("Prénom", with: "Navigateur")
    @session.fill_in("Nom", with: name)
    step(text: "Continuer")
    @session.fill_in("host-query", with: @host_query)
    @session.find(:button, @host_name, wait: 10)
    clicked = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    # Hôte choisi → règlement (aucun actif ici : l'écran s'efface seul) → arrivée envoyée → récapitulatif : mesuré
    # jusqu'au récapitulatif, aller-retour serveur compris.
    step(text: @host_name, kind: :arrival, target: "summary")
    on_arrival&.call("Navigateur #{name}", clicked)
    check_leak!
    step(text: "Terminer")
  rescue StandardError => e
    @errors << "#{e.class}: #{e.message.lines.first.to_s.strip.first(160)}"
    recover!
  end

  private

  def evaluate(script, arg = nil)
    @session.driver.with_playwright_page { |page| arg ? page.evaluate(script, arg: arg) : page.evaluate(script) }
  end

  def screen = evaluate("() => document.querySelector('[data-screen]')?.dataset.screen")

  def step(selector: nil, text: nil, kind: :screen, target: nil)
    result = evaluate(STEP_JS, { selector: selector, text: text, goal: target })
    raise result["error"] if result["error"]

    (kind == :arrival ? @arrivals : @transitions) << { "ms" => result["ms"].round(1), "from" => result["from"], "to" => result["to"] }
    result
  end

  # Aucune trace de l'autre entité dans la page de cette tablette.
  def check_leak!
    html = @session.html
    @leaks << "#{@label} : #{screen}" if [ @other.name, @other.public_id ].any? { |marker| html.include?(marker) }
  end

  # Après une erreur, retour à l'accueil pour la boucle suivante (sans masquer l'erreur, déjà comptée).
  def recover!
    @session.visit("/kiosk")
    @session.find("[data-testid='action-choice']", wait: 20)
  rescue StandardError => e
    @errors << "reprise impossible : #{e.class}"
  end
end
