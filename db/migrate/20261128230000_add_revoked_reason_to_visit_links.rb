# frozen_string_literal: true

# Raison de la révocation d'un lien visiteur (CI finale du 28/11, Axionyx 21h43) : « replaced » quand un lien plus récent
# de même finalité l'a remplacé (nouvel e-mail) ; la page du lien le dit au lieu de « expiré ». Nulle pour les autres
# révocations et pour les lignes d'avant (page habituelle).
class AddRevokedReasonToVisitLinks < ActiveRecord::Migration[8.1]
  def change
    add_column :visit_links, :revoked_reason, :string, limit: 16
  end
end
