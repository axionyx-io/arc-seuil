# frozen_string_literal: true

require "rails_helper"

# Plan du lot 1 §1.3, PERF-02 : premier affichage du kiosque < 2 s et passage d'un écran à l'autre < 300 ms, sur le
# build de production de Vite servi par Puma (environnement test), en émulation iPad, service worker froid puis
# chaud ; médiane de 3 mesures. Résultats versés à tmp/recette/performance.json (rapport de recette).
RSpec.describe "Kiosque : performance (PERF-02)", type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:fcp_limit) { 2000 }
  let(:transition_limit) { 300 }

  before do
    with_tenant(acme) { VisitorType.install_defaults! }
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 1024, height: 768) }
  end

  def playwright_eval(script) = page.driver.with_playwright_page { |playwright| playwright.evaluate(script) }

  # L'entrée « first-contentful-paint » est publiée par le navigateur après la peinture, de façon asynchrone : sous
  # charge, elle peut manquer au moment où l'écran est déjà visible (CI du 02/11/2026). Elle est attendue (5 s au plus)
  # sans que la valeur mesurée change ; absente après 5 s, la spec échoue en le disant.
  def first_contentful_paint
    expect(page).to have_css("[data-testid='action-choice']")
    value = playwright_eval(<<~JS)
      async () => {
        const deadline = performance.now() + 5000;
        let entry;
        while (!(entry = performance.getEntriesByName('first-contentful-paint')[0]) && performance.now() < deadline) {
          await new Promise((resolve) => setTimeout(resolve, 50));
        }
        return entry ? entry.startTime : null;
      }
    JS
    expect(value).not_to be_nil, "aucune entrée first-contentful-paint après 5 s"
    value
  end

  # Clic sur une action puis attente du nouvel écran, mesuré dans la page (performance.now).
  def transition(button_selector, screen)
    playwright_eval(<<~JS)
      async () => {
        const t0 = performance.now();
        document.querySelector(#{button_selector.to_json}).click();
        const deadline = t0 + 5000;
        await new Promise((resolve) => {
          const check = () => document.querySelector('[data-screen=#{screen}]') || performance.now() > deadline ? resolve() : requestAnimationFrame(check);
          check();
        });
        return performance.now() - t0;
      }
    JS
  end

  def median(values) = values.sort[values.size / 2]

  it "affiche le kiosque en moins de 2 s et change d'écran en moins de 300 ms, service worker froid puis chaud" do
    activate_kiosk(create(:kiosk, site: site))
    cold = first_contentful_paint
    expect(service_worker_ready?).to be(true)
    warm = Array.new(3) do
      visit "/kiosk"
      first_contentful_paint
    end
    transitions = Array.new(3) do
      visit "/kiosk"
      expect(page).to have_css("[data-testid='action-choice']")
      [ transition("[data-action=unannounced]", "type"), transition("[data-type=visitor]", "identity") ].max
    end
    results = { cold_fcp_ms: cold.round, warm_fcp_ms: warm.map(&:round), warm_fcp_median_ms: median(warm).round,
                transitions_ms: transitions.map(&:round), transitions_median_ms: median(transitions).round }
    FileUtils.mkdir_p(Rails.root.join("tmp/recette"))
    File.write(Rails.root.join("tmp/recette/performance.json"), JSON.pretty_generate(results.merge(at: Time.current.iso8601)))

    expect([ cold < fcp_limit, median(warm) < fcp_limit, median(transitions) < transition_limit ]).to eq([ true, true, true ]), results.inspect
  end
end
