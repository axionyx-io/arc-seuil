# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-02, REC-03, REC-05, CDC §7.5.
# Passe Safari (WebKit) : même preuve que spec/system/reception/table_actions_reachable_spec.rb
# dans le moteur de l'iPad du poste d'accueil (paysage 1024×768, portrait 768×1024) : sur « Sur site », chaque bouton
# d'action est entier sous les yeux, sans faire défiler le tableau (colonne d'actions collée au bord de sa région) ; la
# page ne défile pas de côté ; Registre, Visites et Colis aussi.
RSpec.describe "Passe Safari (WebKit) : actions des tableaux du back-office à 1024 px", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Siège — Combe-Aubert", tenants: [ acme ]) }

  before { seed_on_site_tables!(acme, site) }

  { ipad_webkit_landscape: "paysage", ipad_webkit_portrait: "portrait" }.each do |driver, orientation|
    it "#{orientation} : Sur site, Registre, Visites et Colis, chaque action entière sous les yeux" do
      driven_by driver
      sign_in_through_ui("a.martin")
      expect(page).to have_css("[data-testid='signed-in']")
      problems = {}
      { "Sur site" => [ "/app#/presence", "[data-testid='presence-rows'] [data-action='depart']", "[data-testid='presence-rows'] tbody :is(button, a)" ],
        "Registre" => [ "/app#/registry", "main table tbody tr", "main table tbody :is(button, a)" ],
        "Visites" => [ "/app#/visits", "main table tbody tr", "main table tbody :is(button, a)" ],
        "Colis" => [ "/app#/parcels", "main table tbody tr", "main table tbody :is(button, a)" ] }.each do |name, (path, ready, actions)|
        visit path
        expect(page).to have_css(ready, minimum: 1)
        webkit_shot("n102-#{orientation}-#{name.parameterize}")
        problems[name] = unreachable_actions(actions)
        expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= page.evaluate_script("window.innerWidth"), name
      end
      expect(problems.reject { |_, v| v.empty? }).to eq({})
    end
  end
end
