# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : réseau coupé (KIO-15)", type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { with_tenant(acme) { VisitorType.install_defaults! } }

  def offline!(value)
    page.driver.with_playwright_page { |playwright| playwright.context.set_offline(value) }
  end

  it "affiche « Adressez-vous à l'accueil », efface la saisie et revient à l'accueil au retour du réseau" do
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    offline!(true)
    expect(page).to have_css("[data-testid='offline']", text: "Adressez-vous à l'accueil.")
    # Audit neutre du 26/11 : la consigne s'affichait deux fois (écran et pied de page).
    expect(page).to have_text("Adressez-vous à l'accueil.", count: 1)
    offline!(false)
    expect(page).to have_css("[data-testid='action-choice']", wait: 10)
    expect(page).to have_no_field("Prénom")
  end

  it "sert la page de repli quand la page est rechargée hors ligne (service worker), sans donnée en cache" do
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css("[data-testid='action-choice']")
    expect(service_worker_ready?).to be(true)
    list_cache = lambda do
      page.driver.with_playwright_page do |playwright|
        playwright.evaluate("async () => { const keys = await caches.keys(); const all = []; for (const k of keys) { for (const r of await (await caches.open(k)).keys()) all.push(new URL(r.url).pathname); } return all; }")
      end
    end
    cached = list_cache.call
    10.times do # la mise en cache des ressources est asynchrone (message de la page au service worker)
      break if cached.grep(%r{\A/vite[^/]*/assets/}).any?

      sleep 0.5
      cached = list_cache.call
    end
    expect(cached).to include("/kiosk-offline.html")
    # Ressources Vite du premier chargement signalées par la page au service worker (relecture PC2).
    expect(cached.grep(%r{\A/vite[^/]*/assets/})).not_to be_empty
    expect(cached.grep(%r{\A/kiosk/})).to eq([]) # aucune réponse du kiosque (état, recherches, arrivées)
    offline!(true)
    page.driver.with_playwright_page { |playwright| playwright.reload }
    expect(page).to have_css("[data-testid='offline-page']", text: "Please go to the reception desk.")
  ensure
    offline!(false)
  end
end
