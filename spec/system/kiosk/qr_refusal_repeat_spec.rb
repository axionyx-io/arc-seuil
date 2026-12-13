# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-03, KIO-07, OPT-02, DISP-02. Lecture continue de la caméra :
# un QR REFUSÉ tenu devant la caméra n'est demandé qu'une fois (relectures du même contenu ignorées tant qu'il reste
# en vue, et 3 s après, QrScanner.vue + lib/qr_repeat.ts), « QR inconnu » reste affiché ; un contenu différent est lu
# aussitôt. Limite de débit de la tablette atteinte (429) : « Patientez quelques secondes », jamais « Adressez-vous à
# l'accueil » seul, et l'écran revient seul à la normale.
RSpec.describe "Kiosque : QR refusé relu en continu par la caméra", :aggregate_failures, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:check_in) do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA")
      visit = create(:visit, site: site, status: "arrived")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site)
    end
  end
  let(:unknown_text) { "Ce QR code n'est pas reconnu. Adressez-vous à l'accueil." }
  # Réponses reçues par la page pour /kiosk/departures, dans l'ordre (relevé Playwright, indépendant de l'horloge simulée).
  let(:departure_log) { [] }

  before { driven_by :ipad_camera }


  def departure_responses = departure_log.dup

  def watch_departures!
    log = departure_log
    log.clear
    page.driver.with_playwright_page do |pw|
      pw.on("response", ->(response) { log << response.status if URI(response.url).path == "/kiosk/departures" })
    end
  end

  def burst(token)
    page.execute_script("for (let i = 0; i < 10; i++) window.dispatchEvent(new CustomEvent('seuil:qr', { detail: arguments[0] }))", token)
    page.execute_script(<<~JS, token)
      let n = 0;
      const again = setInterval(() => { window.dispatchEvent(new CustomEvent('seuil:qr', { detail: arguments[0] })); if (++n === 10) clearInterval(again); }, 100);
    JS
  end

  def on_departure_screen
    watch_departures!
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je quitte le bâtiment"
    expect(page).to have_css("[data-testid='qr-scanner'] video")
  end


  it "ne demande qu'une fois un QR inconnu lu vingt fois, garde « QR inconnu », puis lit aussitôt un QR valide" do
    on_departure_screen
    burst("qr-inconnu-#{SecureRandom.hex(4)}")
    expect(page).to have_css("[data-testid='departure-message']", exact_text: unknown_text)
    3.times do # pendant toute la rafale (1 s) et après
      sleep 0.5
      expect(page).to have_css("[data-testid='departure-message']", exact_text: unknown_text)
    end
    expect(departure_responses).to eq([ 404 ]) # une seule demande, aucun 429
    expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").count }).to eq(1)
    present_qr(with_tenant(acme) { QrToken.departure(check_in) }) # contenu différent : lu aussitôt
    expect(page).to have_css("[data-testid='goodbye']")
    expect(with_tenant(acme) { check_in.reload.left_at }).to be_present
    expect(departure_responses).to eq([ 404, 201 ])
  end

  it "dit « Patientez quelques secondes » quand la limite de la tablette est atteinte (429), jamais « Adressez-vous à l'accueil »", :frozen_clock do
    on_departure_screen
    10.times do |i| # dix QR différents (chacun lu aussitôt) : la limite de 10 par minute et par tablette est atteinte
      present_qr("qr-inconnu-#{i}")
      expect(page).to have_css("[data-testid='departure-message']", exact_text: unknown_text)
      Timeout.timeout(5) { sleep 0.05 until departure_responses.size == i + 1 }
    end
    present_qr("qr-inconnu-de-trop")
    expect(page).to have_css("[data-testid='departure-message']", exact_text: "Patientez quelques secondes, puis réessayez.")
    expect(departure_responses.last).to eq(429)
    sleep 1 # le message reste pendant l'attente de la relance (relance seule : exemples ci-dessous)
    expect(page).to have_css("[data-testid='departure-message']", exact_text: "Patientez quelques secondes, puis réessayez.")
  end

  # Contrôle d'Axionyx du 28/11 22h16 : un QR VALIDE lu pendant la fenêtre 429 n'est plus perdu (écran muet) : chaque 429
  # dit « Patientez… », la borne garde le contenu et le réessaie seule une fois après le délai restant (Retry-After),
  # puis dit le résultat réel. Horloge du serveur figée (fenêtre de la limite), horloge de la page avancée par Playwright.
  describe "relance seule après la limite", :frozen_clock do
    before { driven_by :ipad_landscape }

    def clock = page.driver.with_playwright_page(&:clock)

    # Limite atteinte (10 contenus refusés), puis horloge de la page prise en main (minuteries posées ensuite simulées).
    def exhaust_limit
      on_departure_screen
      10.times do |i|
        present_qr("qr-inconnu-#{i}")
        Timeout.timeout(5) { sleep 0.05 until departure_responses.size == i + 1 }
      end
      page.driver.with_playwright_page { |pw| pw.clock.install }
    end

    # Délai de la relance : restant de la fenêtre de 60 s (Rack::Attack, horloge figée), plafonné à 55 s, + 300 ms.
    let(:remaining_ms) { ([ 60 - (Time.now.to_i % 60), 55 ].min * 1000) + 300 }

    it "garde un QR valide lu pendant la fenêtre 429 et enregistre le départ seul, sans nouveau geste" do
      exhaust_limit
      present_qr(with_tenant(acme) { QrToken.departure(check_in) })
      expect(page).to have_css("[data-testid='departure-message']", exact_text: "Patientez quelques secondes, puis réessayez.")
      expect(departure_responses.last).to eq(429)
      Rack::Attack.cache.store.clear # la fenêtre de la limite est passée
      clock.fast_forward(remaining_ms)
      expect(page).to have_css("[data-testid='goodbye']")
      expect(departure_responses.last).to eq(201)
      with_tenant(acme) do
        expect(check_in.reload.left_at).to be_present
        expect(AuditEvent.where(action: "check_in.left").count).to eq(1)
      end
    end

    it "réaffiche « Patientez… » à un second 429 (relance encore refusée), sans « Adressez-vous à l'accueil »" do
      exhaust_limit
      present_qr(with_tenant(acme) { QrToken.departure(check_in) })
      expect(page).to have_css("[data-testid='departure-message']", exact_text: "Patientez quelques secondes, puis réessayez.")
      clock.fast_forward(remaining_ms) # la limite tient encore (fenêtre du serveur figée) : relance refusée
      Timeout.timeout(5) { sleep 0.05 until departure_responses.size == 12 }
      expect(departure_responses.last(2)).to eq([ 429, 429 ])
      expect(page).to have_css("[data-testid='departure-message']", exact_text: "Patientez quelques secondes, puis réessayez.")
      expect(with_tenant(acme) { check_in.reload.left_at }).to be_nil
    end
  end
end
