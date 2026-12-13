# frozen_string_literal: true

# Visite gardée parce qu'un passage est lié à une signature (ajout seul, ADR-0025 A.2), mais dont les données
# personnelles ont été purgées (RGPD-02) : le registre, les listes et la fiche n'en montrent plus ni le visiteur, ni
# l'entreprise, ni l'hôte (audit neutre du 26/11 : 8 visites « anonymisées » encore nominatives au registre).
class AddAnonymizedAtToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :anonymized_at, :datetime, precision: 6
  end
end
