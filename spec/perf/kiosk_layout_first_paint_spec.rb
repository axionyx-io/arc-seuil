# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 F, ajout (c) d'Axionyx (03/12 01h38) : premier affichage de l'accueil avec un gabarit
# ≤ rendu d'aujourd'hui + 10 %. Mesuré par l'horloge de la PAGE (performance.now() au premier rendu de l'écran d'accueil,
# relevé par un MutationObserver posé avant tout script), même machine, même navigateur.
# Mesure ROBUSTE (Axionyx 08/12 12h37 : sous charge, la référence c50096d6 rougissait 2 à 3 fois sur 5 quand chaque cas
# était mesuré en UN bloc, l'un après l'autre) : un site par cas (« aujourd'hui » sans part publiée, puis un gabarit
# publié par site), chacun avec sa tablette activée dans sa propre session du navigateur ; rounds tours en ALTERNANCE
# (chaque tour mesure tous les cas, loads chargements chacun), comparaison des MÉDIANES de tous les chargements d'un cas.
# Un pic de charge touche ainsi tous les cas du même tour, jamais un seul. Seuil inchangé : + 10 %.
# Chaque chargement prouve ce qu'il mesure (revue de code pf-m1, Axionyx 09/12 12:28Z) : le chemin chronométré est celui
# d'ee4c52fa à l'octet ; un 2e observateur, déclaré après, note le mode du même premier écran d'accueil (gabarit
# publié ou « today »), et la spec échoue s'il n'est pas celui du cas. Un relevé absent ou nul échoue (« −100 % »).
# Hors CI ordinaire (:perf) ; résultat écrit dans tmp/recette/captures/v2-lot4/F/perf.txt.
RSpec.describe "Kiosque : coût du moteur de gabarits au premier affichage (V2-17 F)", :perf, type: :system do
  let(:rounds) { 7 }
  let(:loads) { 6 }
  let(:templates) { %w[split stack centered full_bleed] }

  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }

  before { with_tenant(acme) { VisitorType.install_defaults! } }

  def install_probe
    page.driver.with_playwright_page do |pw|
      pw.add_init_script(script: <<~JS)
        new MutationObserver((_, obs) => {
          if (document.querySelector('.kiosk-screen [data-testid=welcome]')) { window.__welcomeAt = performance.now(); obs.disconnect(); }
        }).observe(document, { childList: true, subtree: true });
        new MutationObserver((_, obs) => {
          const screen = document.querySelector('.kiosk-screen [data-testid=welcome]')?.closest('.kiosk-screen');
          if (!screen) return;
          window.__welcomeMode = screen.classList.contains('kiosk-screen--layout') ? (screen.dataset.template || 'layout?') : 'today';
          obs.disconnect();
        }).observe(document, { childList: true, subtree: true });
      JS
    end
  end

  def first_display(name)
    visit "/kiosk"
    expect(page).to have_css(".kiosk-screen [data-testid='welcome']")
    at, mode = page.evaluate_script("[window.__welcomeAt, window.__welcomeMode]")
    expect(at).to be_a(Numeric).and(be > 0), "#{name} : premier rendu non relevé (#{at.inspect})"
    expect(mode).to eq(name), "#{name} : le rendu relevé était en mode « #{mode} », pas « #{name} »"
    at.to_f # un relevé entier (Integer) ferait une division entière dans le pourcentage affiché
  end

  def publish_template(site_tenant, template)
    with_tenant(acme) do
      layout = KioskLayout.draft_for(site_tenant)
      document = KioskLayoutDocument.from_theme(site_tenant).deep_dup
      document["orientations"].each_value { |o| o["template"] = template }
      layout.document = document
      layout.save!
      KioskPublication.publish!(site_tenant.reload, author: nil)
    end
  end

  def median(values) = values.sort[values.size / 2]

  # Un site par cas, sa tablette activée dans sa propre session du navigateur (« today » : aucune part publiée).
  def prepare_tablet(name, index)
    site = create(:site, name: "Acme — siège #{index + 1}", tenants: [ acme ])
    publish_template(site.site_tenant_for(acme), name) unless name == "today"
    Capybara.using_session("perf-#{name}") do
      page.current_window.resize_to(1024, 768)
      install_probe
      activate_kiosk(create(:kiosk, site: site))
      loads.times { first_display(name) } # chauffe (fichiers Vite en cache, comme une tablette en service)
    end
  end

  # Tours alternés : chaque tour mesure tous les cas ; ordre inversé un tour sur deux (aucun cas toujours premier).
  def alternated_samples(cases)
    samples = cases.to_h { |name| [ name, [] ] }
    rounds.times do |round|
      (round.even? ? cases : cases.reverse).each do |name|
        Capybara.using_session("perf-#{name}") { loads.times { samples[name] << first_display(name) } }
      end
    end
    samples
  end

  it "reste sous le rendu d'aujourd'hui + 10 % pour chaque gabarit (médianes de tours alternés)" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    cases = [ "today", *templates ]
    cases.each_with_index { |name, index| prepare_tablet(name, index) }
    medians = alternated_samples(cases).transform_values { |values| median(values) }
    today = medians.fetch("today")
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    lines = [ format("aujourd'hui (sans part publiée) : %.1f ms", today) ]
    templates.each { |name| lines << format("%-10s : %.1f ms (%+.1f %%)", name, medians[name], (medians[name] / today - 1) * 100) }
    lines << format("%d tours alternés × %d chargements par cas ; durée de la spec %.1f s", rounds, loads, elapsed)
    dir = Rails.root.join("tmp/recette/captures/v2-lot4/F")
    FileUtils.mkdir_p(dir)
    File.write(dir.join("perf.txt"), lines.join("\n") + "\n")
    puts lines
    templates.each { |name| expect(medians[name]).to be <= today * 1.10, "#{name} : #{lines.join(' | ')}" }
  end
end
