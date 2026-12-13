# frozen_string_literal: true

# ADM-13 × RGPD-02 (G5 finale du 28/11, Axionyx 22h49) : la langue mémorisée du visiteur (visitors.locale) et celle de
# ses participations (visit_visitors.locale) sont des préférences personnelles ; RetentionPurge#anonymize_visitor! et
# #purge_visits les vident désormais. Ici, les fiches et participations DÉJÀ anonymisées entre l'ajout de ces colonnes
# (20261128200000) et ce correctif : fiche marquée anonymisée (visitors.anonymized_at, 20261128210000), participation
# d'une visite anonymisée (visits.anonymized_at) ou d'une fiche anonymisée. SQL de données seul, toutes entités.
# Idempotente (ne vise que les langues encore renseignées : rejouée, elle ne touche plus rien) et indépendante du code
# applicatif (SQL seul, aucun modèle) ; jouée par `db:migrate` / `db:prepare` (bascule de la démo), donc par le compte
# admin (config/database.yml : toute tâche db:* prend SEUIL_DATABASE_ADMIN_USER).
class ClearLocaleOfAnonymizedVisitors < ActiveRecord::Migration[8.1]
  def up
    clear_locales!
  end

  def down
    # Rien à rendre : une préférence effacée ne se reconstitue pas.
  end

  # Rend [fiches, participations] vidées.
  def clear_locales!
    visitors = exec_update("UPDATE visitors SET locale = NULL WHERE anonymized_at IS NOT NULL AND locale IS NOT NULL")
    participations = exec_update(<<~SQL.squish)
      UPDATE visit_visitors SET locale = NULL
      WHERE locale IS NOT NULL
        AND (visit_id IN (SELECT id FROM visits WHERE anonymized_at IS NOT NULL)
             OR visitor_id IN (SELECT id FROM visitors WHERE anonymized_at IS NOT NULL))
    SQL
    say "langue vidée : #{visitors} fiche(s), #{participations} participation(s) anonymisée(s)"
    [ visitors, participations ]
  end
end
