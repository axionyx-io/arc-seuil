# frozen_string_literal: true

# Règles conditionnelles du parcours (ADM-14) : écrans sautés selon une réponse du formulaire, par type de visiteur ;
# et, sur le passage, les écrans effectivement sautés à l'arrivée (statistiques : un règlement sauté par une règle
# n'était pas à signer).
class AddFlowRulesToVisitorTypes < ActiveRecord::Migration[8.1]
  def change
    add_column :visitor_types, :flow_rules, :json
    add_column :check_ins, :skipped_screens, :json
  end
end
