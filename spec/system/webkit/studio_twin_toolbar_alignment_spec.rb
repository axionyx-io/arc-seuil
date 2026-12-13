# frozen_string_literal: true

require "rails_helper"

# Coup d'œil d'Axionyx du 07/12 13h48 (b4f7638d) : dans WebKit seulement, le select de langue de la barre de
# la tablette simulée mesurait 47 px contre 44 px pour les boutons de la même rangée (centres à 1,5 px), avec et sans
# erreur, à toutes les largeurs. La mesure de la règle V2-12 (spec/support/field_button_measure.rb, la même que la passe
# Chromium de tout le back-office) est rejouée ici dans WebKit, sur cette rangée : centres ≤ 1 px ET hauteurs égales.
# Exigences couvertes : V2-12 (boutons alignés sur les champs), V2-17 (jumeau de tablette).
RSpec.describe "Passe Safari (WebKit) : barre de la tablette simulée alignée (V2-12)", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich")
    driven_by :webkit_desktop
    map_groups!(acme)
  end

  it "FR/DE/EN, 1440 et 390 px, sans et avec erreur sous le champ : centres ≤ 1 px, hauteurs égales" do
    sign_in_through_ui("b.keller")
    bad = {}
    measured = 0
    %w[fr de en].each do |locale|
      [ [ 1440, 900 ], [ 390, 844 ] ].each do |width, height|
        page.current_window.resize_to(width, height)
        visit "/app?locale=#{locale}#/admin/studio"
        find("iframe.tablet-twin__screen", wait: 10)
        expect(page).to have_css(".studio-twin__tools select", wait: 10)
        [ false, true ].each do |inject|
          m = page.evaluate_script("#{FieldButtonMeasure::MEASURE_JS.strip}(#{inject})")
          measured += m["pairs"]
          bad["#{locale} @#{width}#{' avec erreur' if inject}"] = m["bad"] if m["bad"].any?
        end
        heights = page.evaluate_script(<<~JS)
          [...document.querySelectorAll(".studio-twin__tools select, .studio-twin__tools > button")]
            .map((e) => Math.round(e.getBoundingClientRect().height * 10) / 10)
        JS
        bad["#{locale} @#{width} hauteurs de la barre"] = heights if heights.uniq.size != 1
      end
    end
    expect(measured).to be_positive
    expect(bad).to eq({})
  end
end
