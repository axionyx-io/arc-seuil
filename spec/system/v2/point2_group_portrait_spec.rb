# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, V2-2
# Point 2, réel de la revue de code à la borne (12/12) :
# (a) groupe « déjà venu » : après la fiche, « Qui êtes-vous ? » revenait pour le nombre de participants avec
#     « Champ à remplir » affiché d'emblée (refus du serveur à l'envoi) ; l'écran ne demande plus que ce nombre, sans
#     erreur avant une saisie, et rien de ce que la fiche connaît ;
# (b) iPad en portrait (820 × 1180) : « Ce n'est pas moi » à moitié sous le bas de la carte (en paysage 1024 × 768, sous
#     la carte entier) ; les deux boutons de la fiche restent à l'écran sans défiler.
RSpec.describe "V2 point 2 : groupe « déjà venu » et fiche en portrait", :midday, :roles, type: :system do
  include_context "with a complete returning visitor card"

  # Bas du bouton contre le bas de ce qui le montre : la fenêtre et chaque ancêtre qui rogne ou défile.
  let(:visible_js) do
    <<~JS
      (() => {
        const b = document.querySelector("[data-testid=returning-card-not-me]");
        const r = b.getBoundingClientRect();
        let bottom = window.innerHeight;
        for (let p = b.parentElement; p; p = p.parentElement) {
          const s = getComputedStyle(p);
          if (s.overflowY !== "visible") bottom = Math.min(bottom, p.getBoundingClientRect().bottom);
        }
        const scroller = document.scrollingElement;
        return { top: Math.round(r.top), bottom: Math.round(r.bottom), visibleBottom: Math.round(bottom),
                 scrolled: Math.round(scroller.scrollTop), pageOverflow: scroller.scrollHeight - scroller.clientHeight };
      })()
    JS
  end

  it "groupe : seul le nombre de participants est demandé, sans erreur d'emblée, puis l'arrivée part (820 px)", :aggregate_failures do
    driven_by :ipad_portrait
    open_card
    tap_button("Continuer")
    tap_button("Groupe")
    expect(page).to have_css("h1", text: "Votre groupe")
    expect(page).to have_field("Nombre de participants (vous compris)")
    expect(page).to have_no_css(".kiosk-error")
    expect(page).to have_no_text("Champ à remplir")
    # Rien de ce que la fiche connaît n'est redemandé.
    %w[first_name last_name company email phone job_title salutation].each do |key|
      expect(page).to have_no_css("[data-field='#{key}']")
    end
    expect(page).to have_button("Continuer", disabled: true)
    page.save_screenshot(Rails.root.join("tmp/recette/captures/v2-point2-groupe-participants-820.png").to_s)
    type_into("#field-participants", "4")
    tap_button("Continuer")
    type_into("#host-query", "Fav")
    tap_button("David Favre")
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    with_tenant(acme) do
      check_in = CheckIn.order(:id).last
      expect([ check_in.visitor, check_in.visit.participants_count ]).to eq([ camille, 4 ])
    end
  end

  { ipad_portrait: "portrait-820", ipad_landscape: "paysage-1024" }.each do |driver, name|
    it "#{name} : « Ce n'est pas moi » entièrement visible sans défiler", :aggregate_failures do
      driven_by driver
      open_card
      sleep 0.5
      m = page.evaluate_script(visible_js)
      page.save_screenshot(Rails.root.join("tmp/recette/captures/v2-point2-fiche-#{name}.png").to_s)
      expect(m["scrolled"]).to eq(0), m.inspect
      expect(m["bottom"]).to be <= m["visibleBottom"], m.inspect
      expect(m["top"]).to be >= 0, m.inspect
      # Chaque champ atteint au clavier s'arrête au-dessus du pied collé, jamais dessous.
      hidden = page.evaluate_script(<<~JS)
        (() => {
          const foot = document.querySelector("[data-testid=returning-card-actions]");
          return [...document.querySelectorAll("[data-testid=returning-card] input")].map((input) => {
            input.focus();
            const r = input.getBoundingClientRect();
            return r.bottom > foot.getBoundingClientRect().top + 1 ? input.id : null;
          }).filter(Boolean);
        })()
      JS
      expect(hidden).to eq([])
      # Même parcours au vrai clavier (Tab puis Maj+Tab), défilement du moteur.
      expect(keyboard_walk_faults).to eq([])
    end
  end

  it "clavier, matrice de la revue de code (10 tailles et langues) : bloc du champ entre le haut de la carte et le pied", :aggregate_failures do
    driven_by :ipad_landscape
    RETURNING_MATRIX.each_with_index do |(width, height, lang), i|
      with_page { |pw| pw.set_viewport_size(width: width, height: height) }
      open_card(lang, activate: i.zero?)
      sleep 0.5
      expect(keyboard_walk_faults).to eq([]), "#{width} × #{height} #{lang}"
    end
  end
end
