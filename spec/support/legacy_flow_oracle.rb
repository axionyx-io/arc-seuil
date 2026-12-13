# frozen_string_literal: true

# Référence ADM-14 « parcours en liste moins écrans sautés » pour les épreuves d'équivalence (Journey::Legacy, reprise
# 20261202190214). VisitorType#skipped_screens et #screen_active? sont retirées de l'application (décision Axionyx
# 03/12 00h38 : plus aucune lecture de flow / flow_rules hors de Journey::) ; la règle reste écrite ici, comme 1.0 la
# jouait, pour juger que le graphe donne le même chemin.
module LegacyFlowOracle
  module_function

  # Écrans sautés par les règles pour ces réponses (valeurs déjà typées), dans l'ordre des règles, sans doublon.
  def skipped(flow_rules, answers)
    answers = answers.to_h.stringify_keys
    Array(flow_rules).filter_map { |rule| rule["skip"] if answers.key?(rule["field"]) && answers[rule["field"]] == rule["equals"] }.uniq
  end

  def path(flow, flow_rules, answers) = Array(flow) - skipped(flow_rules, answers)
end
