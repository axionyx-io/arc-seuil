# frozen_string_literal: true

# Jamais d'envoi simulé en production (SMS, Teams) : démarrage refusé si l'un de ces domaines est réglé sur « fake »
# (Seuil::Adapters.production_guard!, G5 Axionyx du 14/11 09h13).
# Secrets de production (revue 0965ca79) : vides, non remplis, de développement ou trop courts → démarrage refusé.
Rails.application.config.after_initialize do
  Seuil::ProductionSecrets.guard!
  Seuil::Adapters.production_guard!
end
