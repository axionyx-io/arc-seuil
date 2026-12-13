# frozen_string_literal: true

# Lien du visiteur réutilisé depuis la fiche de visite (décision d'Axionyx du 28/11, lot C) : le
# jeton signé de l'URL /visit/:token est gardé CHIFFRÉ (encrypts, ADR-0005) tant que le lien est valable, pour que
# « Copier » et « Ouvrir » redonnent le lien en cours sans le révoquer (le lien de l'e-mail reste bon). Effacé dès que le
# lien ne sert plus (échéance, usages épuisés, révocation, visite qui n'est plus attendue : VisitLinkTokenSweepJob),
# supprimé avec la ligne (purge, effacement de la personne). Colonne vide pour les liens émis avant : non réutilisables.
class AddUrlTokenToVisitLinks < ActiveRecord::Migration[8.1]
  def change
    add_column :visit_links, :url_token, :text
  end
end
