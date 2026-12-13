# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-05 (règlement signé), KIO-11 (photo consentie), KIO-12 (consignes de sécurité), VIS-11
# (tâches), ADM-04, ADM-14 : l'intervenant sans rendez-vous passe le parcours sur l'iPad (caméra simulée) DANS L'ORDRE
# RÉGLÉ par l'administrateur, règlement et consignes à leur place, et l'arrivée part en une seule requête acceptée.
# Audit neutre du 26/11 : la borne sautait règlement et consignes, tentait l'enregistrement, essuyait un
# 422, puis montrait ces écrans déjà accompagnés d'un message d'erreur (5 fois sur 5). Une seule arrivée enregistrée,
# avec photo, signature et consignes vues, sans jamais revenir sur un écran déjà fait.
RSpec.describe "Kiosque : règlement et consignes à leur place dans le parcours, sans refus du serveur (KIO-05, KIO-11, KIO-12)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, photo_enabled: true) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  # Écrans montrés, dans l'ordre (attribut data-screen du cadre du kiosque).
  SCREENS_SEEN = <<~JS # rubocop:disable RSpec/LeakyConstantDeclaration
    window.__screens = [];
    new MutationObserver(() => {
      const el = document.querySelector('[data-testid=kiosk-screen]');
      const name = el && el.getAttribute('data-screen');
      if (name && window.__screens[window.__screens.length - 1] !== name) window.__screens.push(name);
    }).observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ['data-screen'] });
    // Réponses des envois d'arrivée (aucun 422 attendu).
    window.__arrivals = [];
    const fetch0 = window.fetch;
    window.fetch = async (...args) => {
      const response = await fetch0(...args);
      if (String(args[0]).includes('/kiosk/check_ins')) window.__arrivals.push(response.status);
      return response;
    };
  JS

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.where.not(key: "contractor").destroy_all
      VisitorType.find_by!(key: "contractor").update!(flow: %w[identity host policy tasks safety photo summary],
                                                     safety_text_i18n: { "fr" => "Gilet orange sur le quai." })
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité du site" },
                      body_i18n: { "fr" => "Port du badge **obligatoire**." })
    end
  end

  it "intervenant : règlement, tâches, consignes et photo dans l'ordre réglé, arrivée acceptée du premier coup" do # rubocop:disable RSpec/ExampleLength -- parcours entier, écran par écran
    driven_by :ipad_camera
    page.driver.with_playwright_page { |pw| pw.context.add_init_script(script: SCREENS_SEEN) }
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    fill_in "Prénom", with: "Léa"
    fill_in "Nom", with: "Monteuse"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
    # Règlement à sa place (après l'hôte), sans message d'erreur.
    read_policy_to_end
    expect(page).to have_no_css(".kiosk-error")
    sign_on_pad
    click_button "J'ai lu et j'accepte"
    all("[data-testid='tasks'] input[type='checkbox']").each(&:click)
    click_button "Je confirme"
    expect(page).to have_css("[data-testid='safety-text']", text: "Gilet orange sur le quai.")
    expect(page).to have_no_css(".kiosk-error")
    click_button "J'ai pris connaissance des consignes"
    find("[data-testid='photo-consent'] input").click
    click_button "Prendre la photo"
    click_button "Continuer"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")

    screens = page.evaluate_script("window.__screens").drop_while { |s| s != "identity" }
    expect(screens).to eq(%w[identity host policy tasks safety photo summary])
    expect(page.evaluate_script("window.__arrivals")).to eq([ 201 ])
    state = with_tenant(acme) do
      check_in = CheckIn.sole
      [ check_in.photo.attached?, check_in.safety_viewed_at.present?, Signature.where(check_in: check_in).count,
        Task.where(visitor_id: check_in.visitor_id).where.not(confirmed_at: nil).count ]
    end
    expect(state).to eq([ true, true, 1, 2 ])
  end
end
