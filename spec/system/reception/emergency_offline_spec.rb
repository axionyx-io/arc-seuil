# frozen_string_literal: true

require "rails_helper"

# DISP-03 / URG-05 / Q-L2-9 : sur le poste d'accueil, la dernière liste d'urgence en PDF reste consultable hors ligne,
# avec son heure ; seulement pour un rôle autorisé ; effacée à la déconnexion.
RSpec.describe "Poste d'accueil : liste d'urgence hors ligne (URG-05, DISP-03)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: site), site: site, visitor: create(:visitor, first_name: "Marie", last_name: "Curie")) }
  end

  def evaluate(script) = page.driver.with_playwright_page { |playwright| playwright.evaluate(script) }

  # Copies rangées par la page : chemins et, pour la première, si le corps est bien chiffré (pas d'en-tête %PDF).
  def cached_pdfs
    evaluate(<<~JS)
      async () => {
        const out = [];
        for (const name of await caches.keys()) {
          if (!name.startsWith('seuil-emergency')) continue;
          const cache = await caches.open(name);
          for (const r of await cache.keys()) out.push(new URL(r.url).pathname + new URL(r.url).search);
        }
        return out;
      }
    JS
  end

  def first_body_is_plain_pdf
    evaluate("async () => { for (const n of await caches.keys()) { if (!n.startsWith('seuil-emergency')) continue; const c = await caches.open(n); const [r] = await c.keys(); if (r) return (await (await c.match(r)).text()).startsWith('%PDF'); } return null; }")
  end

  def offline_reload
    offline!(true)
    page.driver.with_playwright_page { |playwright| playwright.reload }
  end

  def offline!(value) = page.driver.with_playwright_page { |playwright| playwright.context.set_offline(value) }

  it "garde la dernière liste en PDF, la sert hors ligne avec son heure, et l'efface à la déconnexion" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    cached = []
    20.times do
      cached = cached_pdfs
      break if cached.any?

      sleep 0.5
    end
    expect(cached).to eq([ "/app/emergency.pdf?site=#{site.public_id}" ])
    expect(first_body_is_plain_pdf).to be(false) # chiffrée sur le poste
    offline_reload
    expect(page).to have_css("[data-testid='offline-emergency'] a.pdf", text: "Acme")
    expect(find("[data-testid='offline-emergency'] a.pdf")["data-generated-at"]).to be_present
    offline!(false)
    visit "/app"
    expect(page).to have_css("[data-testid='signed-in']")
    find("[data-testid='account-menu']").click # déconnexion par le menu du compte (coque ADR-0027)
    click_button "Se déconnecter"
    expect(page).to have_button("Continuer")
    expect(cached_pdfs).to eq([])
  ensure
    offline!(false)
  end

  # Une évacuation arrive à toute heure (passe WebKit de répétition du 28/11) : la copie est faite et servie hors ligne le
  # matin, le soir, à la dernière minute de la journée du site et un dimanche. Serveur ET page à la même heure (la page
  # juge l'échéance à son horloge) ; dates toujours à venir (un cookie déjà échu serait refusé par le navigateur).
  {
    "lundi 7 h" => ->(d) { d += 1 until d.monday?; [ d, 7, 0 ] },
    "20 h" => ->(d) { [ d + 1, 20, 0 ] },
    "23 h 59" => ->(d) { [ d + 1, 23, 59 ] },
    "dimanche 10 h" => ->(d) { d += 1 until d.sunday?; [ d, 10, 0 ] }
  }.each do |label, at|
    it "fait la copie et la sert hors ligne à toute heure : #{label} (heure du site)" do
      zone = Time.find_zone("Europe/Zurich")
      day, hour, min = at.call(zone.today + 1)
      travel_to(zone.local(day.year, day.month, day.day, hour, min)) do
        with_tenant(acme) { CheckIn.update_all(arrived_at: 1.hour.ago) }
        browser_clock_at_server_time!
        sign_in_through_ui("a.martin")
        expect(page).to have_css("[data-testid='signed-in']")
        cached = []
        20.times do
          cached = cached_pdfs
          break if cached.any?

          sleep 0.5
        end
        expect(cached).to eq([ "/app/emergency.pdf?site=#{site.public_id}" ])
        offline_reload
        expect(page).to have_css("[data-testid='offline-emergency'] a.pdf", text: "Acme")
      end
    ensure
      offline!(false)
    end
  end

  # Échéances rangées (horloge du poste), en clair dans le cache comme pour la purge.
  def cached_deadlines
    evaluate(<<~JS).map { |ms| Time.zone.at(ms / 1000.0) }
      async () => {
        const out = [];
        for (const name of await caches.keys()) {
          if (!name.startsWith('seuil-emergency')) continue;
          const cache = await caches.open(name);
          for (const r of await cache.keys()) out.push(Date.parse((await cache.match(r)).headers.get('X-Seuil-Offline-Expires-At')));
        }
        return out;
      }
    JS
  end

  def wait_for_deadline(&condition)
    deadlines = []
    40.times do
      deadlines = cached_deadlines
      break if deadlines.any?(&condition)

      sleep 0.25
    end
    deadlines
  end

  def next_day_at(hour, min = 0)
    zone = Time.find_zone("Europe/Zurich")
    day = zone.today + 1
    zone.local(day.year, day.month, day.day, hour, min)
  end

  # Passage de minuit (passe WebKit de répétition du 28/11) : la copie de fin de journée (échéance 23:59:59.999) est
  # remplacée par celle du nouveau jour juste après minuit ; avant minuit, une copie valable est toujours là.
  it "remplace la copie de fin de journée par celle du nouveau jour au passage de minuit (23:58 → 00:00:30)" do
    start = next_day_at(23, 58)
    midnight = start + 2.minutes
    travel_to(start)
    # L'horloge de la page part de l'heure du serveur (figée) puis AVANCE en temps réel : l'échéance rapportée à la page
    # vaut minuit + le temps réellement écoulé jusqu'à la lecture (3 s mesurées sous charge, 03/12). Tolérance BORNÉE par
    # ce temps mesuré (horloge monotone), jamais plus : un jour ou un fuseau faux reste rouge (prouvé par
    # mutants).
    clock_set_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    browser_clock_at_server_time!
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    first = wait_for_deadline { |d| d > browser_now }
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - clock_set_at
    expect(first.max).to be_between(midnight - 1.second, midnight + elapsed.seconds + 1.second)
    # 23:59:00 à la page : relecture 1 min avant l'échéance, le serveur ne peut pas la prolonger (fin de journée).
    browser_clock_forward!(61.seconds)
    sleep 1
    expect(cached_deadlines.max).to be > browser_now # 23:59:0x : copie toujours valable
    # Le serveur passe minuit ; la page relit 250 ms après l'échéance de sa copie.
    travel_to(midnight + 1.second)
    browser_clock_forward!(61.seconds)
    renewed = wait_for_deadline { |d| d > midnight + 7.hours }
    expect(renewed.max).to be_within(5.seconds).of(midnight + 1.second + 8.hours)
    expect(browser_now).to be_between(midnight, midnight + 40.seconds) # 00:00:0x à 00:00:30 environ
    offline_reload
    expect(page).to have_css("[data-testid='offline-emergency'] a.pdf", text: "Acme")
  ensure
    offline!(false)
    travel_back
  end

  # Horloge du poste décalée : l'échéance est rapportée à l'horloge du poste depuis la durée de vie donnée par le serveur.
  it "garde une copie valable sur un poste en avance de 9 h" do
    travel_to(next_day_at(12)) do
      browser_clock_at_server_time!(skew: 9.hours)
      sign_in_through_ui("a.martin")
      expect(page).to have_css("[data-testid='signed-in']")
      deadlines = wait_for_deadline { |d| d > browser_now }
      expect(deadlines.max).to be_within(30.seconds).of(browser_now + 8.hours)
      offline_reload
      expect(page).to have_css("[data-testid='offline-emergency'] a.pdf", text: "Acme")
    end
  ensure
    offline!(false)
  end

  it "ne sert aucune copie au-delà de l'échéance du serveur sur un poste en retard de 9 h" do
    travel_to(next_day_at(12)) do
      browser_clock_at_server_time!(skew: -9.hours)
      sign_in_through_ui("a.martin")
      expect(page).to have_css("[data-testid='signed-in']")
      deadlines = wait_for_deadline { |d| d > browser_now }
      expect(deadlines.max).to be_within(30.seconds).of(browser_now + 8.hours) # et non « + 17 h »
      offline_reload
      expect(page).to have_css("[data-testid='offline-emergency'] a.pdf", text: "Acme")
      browser_clock_forward!(8.hours + 1.minute) # échéance du serveur (20 h) passée, hors ligne
      page.driver.with_playwright_page(&:reload)
      expect(page).to have_css("[data-testid='offline-emergency']", text: "procédure papier")
    end
  ensure
    offline!(false)
  end

  it "refuse une copie dont l'échéance a été prolongée dans le cache (échéance authentifiée)" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    20.times { cached_pdfs.any? ? break : sleep(0.5) }
    evaluate(<<~JS)
      async () => {
        for (const n of await caches.keys()) {
          if (!n.startsWith('seuil-emergency')) continue;
          const c = await caches.open(n);
          for (const r of await c.keys()) {
            const old = await c.match(r);
            const h = new Headers(old.headers);
            h.set('X-Seuil-Offline-Expires-At', new Date(Date.now() + 7 * 86400000).toISOString());
            await c.put(r, new Response(await old.arrayBuffer(), { headers: h }));
          }
        }
      }
    JS
    offline_reload
    expect(page).to have_css("[data-testid='offline-emergency']", text: "procédure papier")
    expect(page).to have_no_css("a.pdf")
  ensure
    offline!(false)
  end

  it "ne montre rien hors ligne sans le marqueur de la session (expirée, fermée ailleurs) et efface la copie (G5 PC3)" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    20.times { cached_pdfs.any? ? break : sleep(0.5) }
    expect(cached_pdfs).not_to be_empty
    evaluate("() => { document.cookie = 'seuil_offline_id=; max-age=0; path=/app'; }") # comme à l'expiration de la session
    offline_reload
    expect(page).to have_css("[data-testid='offline-emergency']", text: "procédure papier")
    expect(page).to have_no_css("a.pdf")
    expect(cached_pdfs).to eq([])
  ensure
    offline!(false)
  end

  it "ne garde aucune copie pour un rôle sans evacuation.manage ni export.emergency (hôte)" do
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    sleep 1
    expect(evaluate("async () => (await caches.keys()).length")).to eq(0)
  end
end
