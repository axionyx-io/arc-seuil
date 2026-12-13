# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ACC-01 (WCAG 3.3.1), V2-17. Démo 272f0f55 (relecture2 08/12 17h53, Axionyx 18h53) : un brouillon
# refusé par le serveur (422 { problems }) s'affichait « Enregistrement impossible : réessayez. », problèmes ignorés.
# Comme relecture2 (422 simulé dans le navigateur), le refus est provoqué : les garde-fous de l'écran empêchent d'envoyer
# un document refusé ; ici le serveur refuse vraiment (validation du modèle), seule la cause est imposée.
RSpec.describe "Studio › Apparence : brouillon refusé, phrases du serveur", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }
  end

  # Regeste ba07fed1 (relecture2 08/12 18:17Z ; lot après livraison, Axionyx 09/12 09h26) : à 390 px le message naissait
  # sous la barre d'onglets du bas. Il doit être entier à l'écran, au-dessus de cette barre, à toute largeur.
  def failure_visible?
    page.evaluate_script(<<~JS)
      (() => { const m = document.querySelector("[data-testid='appearance-failure']"); if (!m) return false;
        const r = m.getBoundingClientRect(); const bar = document.querySelector('.tabbar');
        const floor = bar && getComputedStyle(bar).display !== 'none' ? bar.getBoundingClientRect().top : innerHeight;
        const hit = document.elementFromPoint(r.left + Math.min(r.width / 2, 40), r.bottom - 2);
        return r.top >= 0 && r.bottom <= floor && !!hit && m.contains(hit); })()
    JS
  end

  [ [ 1280, 800 ], [ 390, 844 ] ].each do |width, height|
    it "#{width} px : Enregistrer un brouillon refusé, la phrase du problème entière à l'écran, jamais « Enregistrement impossible : réessayez. »" do
      page.current_window.resize_to(width, height)
      refuse_and_check
      expect(failure_visible?).to be(true), "message sous la barre du bas ou hors de l'écran (#{width} px)"
    end
  end

  def refuse_and_check
    sign_in_through_ui("b.keller")
    visit "/app#/admin/studio"
    within("nav.studio-tabs") { click_button "Apparence" }
    find("[data-testid='template-landscape-stack']", wait: 15).click
    allow_any_instance_of(KioskLayout).to receive(:problems).and_return([ "text_length:intro:280" ]) # rubocop:disable RSpec/AnyInstance
    allow_any_instance_of(KioskLayout).to receive(:valid?).and_return(false) # rubocop:disable RSpec/AnyInstance
    # Geste réel : le bouton amené juste au-dessus du bas de l'écran (barre d'onglets à 390 px), puis touché.
    page.execute_script(<<~JS, find("[data-testid='appearance-save']"))
      arguments[0].scrollIntoView({ block: "end" }); window.scrollBy(0, 70);
    JS
    find("[data-testid='appearance-save']").click
    expect(page).to have_css("[data-testid='appearance-tab'] [role='alert']",
                             text: "Texte trop long sur le bloc intro (au plus 280 caractères).", wait: 10)
    expect(page).to have_no_text("Enregistrement impossible")
  end
end
