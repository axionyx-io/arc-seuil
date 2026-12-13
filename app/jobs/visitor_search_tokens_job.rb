# frozen_string_literal: true

# Remplissage automatique des jetons de recherche du carnet (VIS-10, exigence d'Axionyx du
# 28/11 12h58, lot C). Récurrent (config/recurring.yml, toutes les 5 minutes, donc dès le démarrage de bin/jobs) et
# UNIQUE (une seule exécution à la fois) : pour chaque entité non marquée terminée, un passage d'au plus MAX_BATCHES lots
# de 500 fiches, repris au dernier identifiant traité, puis la marque « terminé » quand il ne reste rien. Quand toutes les
# entités sont terminées, il ne fait rien (une requête). Ne bloque ni le démarrage ni une requête : tâche de fond.
# Une fiche créée ou renommée reçoit ses jetons par le modèle (aucun chemin ne les contourne : spec du job), la marque
# reste donc vraie. Reprise à la main : bin/rails seuil:visitors:search_tokens (docs/exploitation.md).
class VisitorSearchTokensJob < ApplicationJob
  MAX_BATCHES = 200

  tenant_optional!
  queue_as :default
  limits_concurrency to: 1, key: "visitor_search_tokens", duration: 30.minutes

  def perform(batch: VisitorSearchToken::BATCH, max_batches: MAX_BATCHES)
    Tenant.where(visitor_search_tokens_ready_at: nil).order(:id).find_each do |tenant|
      VisitorSearchToken.fill_tenant!(tenant, batch: batch, max_batches: max_batches)
    end
  end
end
