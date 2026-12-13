# frozen_string_literal: true

# V2-18 (ADR-0031 §6) : empreintes courtes des versions publiées que la tablette affiche, une par entité servie (site
# partagé). Chaînes opaques de 16 caractères hexadécimaux, aucune donnée : l'administration d'une entité y cherche SA
# version effective sans lire les autres entités.
class AddAppliedReleasesToKiosks < ActiveRecord::Migration[8.1]
  def change
    add_column :kiosks, :applied_releases, :json
  end
end
