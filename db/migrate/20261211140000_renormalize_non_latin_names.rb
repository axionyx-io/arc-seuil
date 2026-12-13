# frozen_string_literal: true

# Noms non latins (lot du 11/12) : recalcule les noms normalisés vidés par l'ancienne normalisation, et les jetons de
# recherche des visiteurs concernés (NameNormalizationBackfill). Idempotente ; une fiche latine n'est pas écrite.
# Migration de données (maintenance) : parcourt les entités et agit dans la portée de chacune.
class RenormalizeNonLatinNames < ActiveRecord::Migration[8.1]
  def up
    say_with_time("noms normalisés recalculés") { NameNormalizationBackfill.run!.tap { |changed| say(changed.inspect, true) } }
  end

  def down
    # L'ancienne valeur (vide) n'avait aucun usage correct : rien à défaire.
  end
end
