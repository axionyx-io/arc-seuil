# frozen_string_literal: true

require "rails_helper"

# En-tête du Studio de la tablette (geste final des 18 points, Axionyx 08/12 10h14) : à 1440 px, la liste « Site » (libellé
# au-dessus) était 9 px plus bas que les onglets Parcours/Apparence/Textes. Mesure du robot du point 12
# (FieldButtonMeasure, paire nommée de l'en-tête) : centres ≤ 1 px et hauteurs égales, donc bas alignés.
# Exigences couvertes : V2-12 (contrôles d'une rangée alignés), V2-17 (Studio).
RSpec.describe "Studio : liste « Site » alignée sur les onglets de l'en-tête", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme SA — siège", tenants: [ acme ], time_zone: "Europe/Zurich")
    create(:site, name: "Acme SA — dépôt", tenants: [ acme ], time_zone: "Europe/Zurich")
    map_groups!(acme)
  end

  it "1440, 1280 et 390 px, FR/DE/EN : bas de la liste « Site » = bas des onglets (± 1 px) ; au téléphone, onglets dessous sans vide ajouté" do
    sign_in_through_ui("b.keller")
    [ 1440, 1280, 390 ].each do |width|
      page.current_window.resize_to(width, 900)
      %w[fr de en].each do |locale|
        visit "/app?locale=#{locale}#/admin/studio"
        find(".studio-head .studio-site select", wait: 15)
        find(".studio-head .studio-tab", match: :first)
        result = page.evaluate_script("#{FieldButtonMeasure::MEASURE_JS.strip}(false)")
        head = result["bad"].grep(/select.*«/)
        bottoms = page.evaluate_script("[document.querySelector('.studio-head .studio-site select').getBoundingClientRect().bottom, " \
                                       "document.querySelector('.studio-head .studio-tab').getBoundingClientRect().bottom]")
        page.save_screenshot(Rails.root.join("tmp/recette/captures/studio-head-#{width}-#{locale}.png").to_s) if locale == "fr"
        aligned = width == 390 || (bottoms[0] - bottoms[1]).abs <= 1 # à 390 px, les onglets passent à la ligne
        expect([ head, aligned ]).to eq([ [], true ]), "#{width} px #{locale} : #{head.inspect} #{bottoms.inspect}"
        # Passés à la ligne : pas de vide ajouté au-dessus des onglets (écart de rangée de 12 px seulement).
        expect(bottoms[1] - 44 - bottoms[0]).to be <= 13 if width == 390
      end
    end
  end
end
