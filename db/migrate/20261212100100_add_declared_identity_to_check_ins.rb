# frozen_string_literal: true

# Point 2 de la fiche V2 (« Je suis déjà venu·e ») : la borne n'écrit jamais la fiche du contact. Ce que la personne a
# DÉCLARÉ à cette arrivée (civilité, entreprise, fonction) est porté par le PASSAGE, chiffré, et imprimé (badge,
# étiquette, liste d'évacuation, registre, présences, avis à l'hôte) à la place de la fiche ; vide = la fiche.
class AddDeclaredIdentityToCheckIns < ActiveRecord::Migration[8.1]
  def change
    add_column :check_ins, :declared_salutation, :string, limit: 2
    add_column :check_ins, :declared_company, :text
    add_column :check_ins, :declared_job_title, :text
  end
end
