# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-07, KIO-08. Lecture continue de la caméra (contrôle d'Axionyx du 28/11, suite de la mesure
# des départs simultanés) : la caméra relit le même QR de sortie de nombreuses fois par seconde. Après un départ réussi,
# la borne n'envoie aucune autre demande (garde « busy / done » de Departure.vue, caméra coupée avec l'écran) et reste
# sur « Au revoir » jusqu'au retour à l'accueil, sans jamais afficher « QR inconnu ».
RSpec.describe "Kiosque : QR de sortie relu en continu par la caméra (KIO-07)", type: :system do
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

  before { driven_by :ipad_camera }

  def departure_posts = page.evaluate_script("performance.getEntriesByType('resource').filter((e) => new URL(e.name).pathname === '/kiosk/departures').length")

  it "n'envoie qu'un départ pour un QR lu vingt fois de suite, coupe la caméra et reste sur « Au revoir »", :aggregate_failures do
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je quitte le bâtiment"
    expect(page).to have_css("[data-testid='qr-scanner'] video")
    token = with_tenant(acme) { QrToken.departure(check_in) }
    # Rafale de la caméra : dix lectures dans la même tâche, puis dix autres étalées pendant la réponse et après.
    page.execute_script("for (let i = 0; i < 10; i++) window.dispatchEvent(new CustomEvent('seuil:qr', { detail: arguments[0] }))", token)
    page.execute_script(<<~JS, token)
      let n = 0;
      const again = setInterval(() => { window.dispatchEvent(new CustomEvent('seuil:qr', { detail: arguments[0] })); if (++n === 10) clearInterval(again); }, 100);
    JS
    expect(page).to have_css("[data-testid='goodbye']")
    expect(page).to have_no_css("[data-testid='qr-scanner']") # caméra coupée avec l'écran de lecture (KIO-08)
    3.times do # pendant toute la rafale (1 s) et après : toujours « Au revoir », jamais « QR inconnu »
      sleep 0.5
      expect(page).to have_css("[data-testid='goodbye']").and have_no_css("[data-testid='departure-message']")
      expect(page).to have_no_content("n'est pas reconnu")
    end
    expect(departure_posts).to eq(1)
    with_tenant(acme) do
      expect(check_in.reload.left_at).to be_present
      expect(AuditEvent.where(action: "check_in.left").count).to eq(1)
      expect(AuditEvent.where(action: "kiosk.qr_rejected").count).to eq(0)
    end
    click_button "Terminer" # V2-5 : « Au revoir » reste jusqu'à « Terminer » (ou 5 min sans geste)
    expect(page).to have_css("[data-testid='action-choice']")
  end
end
