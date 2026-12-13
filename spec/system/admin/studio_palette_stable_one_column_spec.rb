# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04 (éditeur de parcours stable), V2-14 (Studio, onglet Parcours), V2-17 (Studio sur iPad).
# Décision du 12/12 (correctif Studio 1180) : en une colonne (iPad en paysage 1024 px, 1181 px), la palette d'étapes est
# SOUS la ligne, qui s'allonge d'une station à chaque ajout ; la palette descendait sous le doigt. Elle reste maintenant
# à sa place à l'écran (la page défile de la hauteur ajoutée), comme en deux colonnes (flow_editor_stable_spec, 1280 px).
# Réel de la revue de code sur 191948c7 (12/12) : en DEUX colonnes, le focus de la nouvelle station faisait défiler la page vers elle
# quand elle sortait de l'écran (WebKit : la palette sautait de 43 à 125 px) ; focus sans défilement depuis, prouvé
# ici à 1280 et 1440 px avec une fenêtre basse (la fin de la ligne est sous le bord de l'écran).
RSpec.describe "Studio : la palette reste sous le doigt quand une étape est ajoutée (une et deux colonnes)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def tops = page.evaluate_script("Array.from(document.querySelectorAll('[data-testid=journey-palette] button')).map((b) => Math.round(b.getBoundingClientRect().top))")

  def one_column? = page.evaluate_script("getComputedStyle(document.querySelector('.journeys')).gridTemplateColumns.split(' ').length") == 1

  # Un exemple par largeur : session neuve, brouillon vierge (aucune navigation sur un brouillon modifié).
  [ 1024, 1181 ].each do |width|
    it "#{width} px : palette sous la ligne, à la même place à l'écran après deux ajouts" do
      sign_in_through_ui("b.keller")
      page.current_window.resize_to(width, 900)
      open_studio_journey("Livreur")
      expect(one_column?).to be(true), "#{width} px : une colonne attendue"
      # Palette amenée au milieu de l'écran, comme quand on la touche du doigt.
      page.execute_script("document.querySelector('[data-testid=journey-palette]').scrollIntoView({ block: 'center' })")
      before = tops
      expect(before.size).to be >= 2
      add_journey_step("Photo")
      expect(page).to have_css("[data-testid='journey-line'] [role='treeitem'][aria-label^='Photo']")
      expect(tops).to eq(before), "#{width} px, après « Photo »"
      add_journey_step("Points de sécurité")
      expect(page).to have_css("[data-testid='journey-line'] [role='treeitem'][aria-label^='Points de sécurité']")
      expect(tops).to eq(before), "#{width} px, après « Points de sécurité »"
    end
  end

  [ 1280, 1440 ].each do |width|
    it "#{width} px (deux colonnes, fenêtre basse) : la palette ne bouge pas quand la nouvelle station sort de l'écran" do
      sign_in_through_ui("b.keller")
      page.current_window.resize_to(width, 560)
      open_studio_journey("Intervenant")
      expect(one_column?).to be(false), "#{width} px : deux colonnes attendues"
      page.execute_script("document.querySelector('[data-testid=journey-palette]').scrollIntoView({ block: 'start' })")
      before = tops
      expect(before.size).to be >= 2
      add_journey_step("Photo")
      expect(page).to have_css("[data-testid='journey-line'] [role='treeitem'][aria-label^='Photo']")
      expect(tops).to eq(before), "#{width} px, après « Photo »"
      add_journey_step("Consignes ou vidéo de sécurité")
      expect(page).to have_css("[data-testid='journey-line'] [role='treeitem'][aria-label^='Consignes']")
      expect(tops).to eq(before), "#{width} px, après « Consignes »"
    end
  end
end
