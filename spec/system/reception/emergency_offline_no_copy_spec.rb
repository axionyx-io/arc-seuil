# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-05, DISP-03.
# (relecture du guide du 29/11, p. 166) : la page de repli hors ligne de la liste d'urgence disait
# « Copie de la dernière session autorisée sur ce poste (), avec son heure » quand aucune copie n'existe sur le poste : la
# parenthèse vide restait affichée. Elle n'apparaît qu'avec le nom de l'entité de la copie ; sans copie, la phrase se lit
# sans parenthèse et la page renvoie à la procédure papier.
RSpec.describe "Liste d'urgence hors ligne : sans copie, pas de parenthèse vide", type: :system do
  it "sans copie sur le poste : aucune « () », procédure papier annoncée" do
    visit "/app-emergency-offline.html"
    expect(page).to have_css("[data-testid='offline-emergency']", text: "utilisez la procédure papier")
    expect(page).to have_text("Copie de la dernière session autorisée sur ce poste, avec son heure")
    expect(page.text).not_to include("()")
    expect(page).to have_no_css("[data-testid='offline-owner']", visible: true)
  end
end
