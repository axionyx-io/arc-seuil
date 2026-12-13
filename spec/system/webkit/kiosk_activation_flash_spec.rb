# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-01, KIO-14, OPT-02, ADM-16, CDC §7.5.
# Passe Safari (WebKit) : même preuve que spec/system/kiosk/activation_flash_footer_spec.rb dans le
# moteur de l'iPad. Message « Tablette « … » activée. » affiché sous le bandeau de démonstration : le pied du panneau (nom
# du site et entrée) reste entier dans la fenêtre et la page ne défile pas, en paysage 1024×768 et en portrait 768×1024.
RSpec.describe "Passe Safari (WebKit) : message d'activation et pied de la borne", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) do
    create(:site, name: "Siège — Combe-Aubert", tenants: [ acme ],
                  entrances: [ { "key" => "main", "name_i18n" => { "fr" => "Entrée principale" } },
                               { "key" => "quai", "name_i18n" => { "fr" => "Quai des livraisons" } } ])
  end

  before { allow(Seuil::Demo).to receive(:enabled?).and_return(true) }

  def footer_box
    page.evaluate_script(<<~JS)
      (() => { window.scrollTo(0, 0);
        const b = document.querySelector('.kiosk-site').getBoundingClientRect();
        return { bottom: b.bottom, height: window.innerHeight, scroll: document.documentElement.scrollHeight }; })()
    JS
  end

  def footer_whole!
    box = footer_box
    expect(box["bottom"]).to be <= box["height"] + 0.5
    expect(box["scroll"]).to be <= box["height"] + 1
  end

  { ipad_webkit_landscape: "paysage", ipad_webkit_portrait: "portrait" }.each do |driver, orientation|
    it "#{orientation} : message affiché puis retiré, pied entier, page sans défilement" do
      driven_by driver
      code = create(:kiosk, name: "Tablette du hall", site: site, entrance_key: "quai").issue_activation_code!
      visit "/kiosk"
      fill_in "code", with: code
      finger_tap("Activer")
      expect(page).to have_css("body > .flash[role=status]", text: "Tablette « Tablette du hall » activée.")
      expect(page).to have_css(".kiosk-site", text: "Siège — Combe-Aubert — Quai des livraisons")
      webkit_shot("kiosque-n89-#{orientation}-message")
      footer_whole!
      expect(page).to have_no_css("body > .flash", wait: 12)
      footer_whole!
    end
  end
end
