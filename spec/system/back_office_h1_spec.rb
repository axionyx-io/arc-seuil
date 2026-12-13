# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : §7.5 (WCAG 2.1 AA, 1.3.1 et 2.4.6 ; audit neutre du 26/11, accessibilité : aucun titre de
# niveau 1 sur les écrans du back-office). Chaque vue et chaque fiche a exactement un titre de niveau 1, son titre.
RSpec.describe "Back-office : un titre de niveau 1 par écran", type: :system do
  before { Seuil::Seeds::Demo.new.run }

  def h1_count(route)
    visit "/app#{route == '/' ? '' : "##{route}"}"
    expect(page).to have_css("main", wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
    page.all("h1", visible: true).size
  end

  # Vues dont le fichier est modifié par le lot principal du 27/11 (Intégrations, Envois, fiche d'un site et d'un
  # règlement) : leur titre passe en h1 avec ce lot ; la liste se vide alors.
  let(:pending_in_main_lot) { [] }

  it "montre un seul titre de niveau 1 sur chaque vue du back-office" do
    driven_by :ipad_landscape
    sign_in_through_ui("b.keller")
    counts = (BackOfficeViews::ALL - pending_in_main_lot).to_h { |route| [ route, h1_count(route) ] }
    expect(counts.reject { |_, n| n == 1 }).to eq({})
  end
end
