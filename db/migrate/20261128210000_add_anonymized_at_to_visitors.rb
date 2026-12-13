# frozen_string_literal: true

# Fiche visiteur gardée parce qu'elle est liée à une signature (ajout seul, ADR-0025 A.2) mais anonymisée par la purge de
# conservation ou l'effacement (RetentionPurge#anonymize_visitor!, RGPD-02, RGPD-04) : le carnet d'adresses et la
# recherche de contacts (VIS-10) ne la montrent plus (observation du contrôle qualité du 28/11 : une fiche « — »
# apparaissait chaque nuit). Aucun autre champ ne la distinguait : un nom normalisé vide est aussi celui d'un visiteur
# en écriture non latine.
#
# Fiches DÉJÀ anonymisées : marquées ici, au critère exact de RetentionPurge#anonymize_visitor! (inchangé depuis
# ff68abbb, 23/10) : `first_name: nil, last_name: "—", company: nil, email: nil, phone: nil, custom_fields: nil,
# owner_user_id: nil`. Les champs nuls se lisent en SQL (un nil chiffré reste NULL) ; le nom de famille est chiffré de
# façon non déterministe, il est donc déchiffré et comparé à « — » sur les seules candidates. Date posée : celle de la
# dernière modification de la fiche (l'anonymisation la modifie), à défaut de mieux.
class AddAnonymizedAtToVisitors < ActiveRecord::Migration[8.1]
  ANONYMOUS = "—"

  # Modèle propre à la migration : indépendant des évolutions de Visitor (portée d'entité, rappels).
  class MigrationVisitor < ActiveRecord::Base
    self.table_name = "visitors"
    encrypts :last_name
  end

  def up
    add_column :visitors, :anonymized_at, :datetime, precision: 6
    add_index :visitors, %i[tenant_id anonymized_at]
    mark_already_anonymized!
  end

  def down
    remove_index :visitors, %i[tenant_id anonymized_at]
    remove_column :visitors, :anonymized_at
  end

  # Rend le nombre de fiches marquées.
  def mark_already_anonymized!
    MigrationVisitor.reset_column_information
    candidates = MigrationVisitor.where(anonymized_at: nil, first_name: nil, company: nil, email: nil, phone: nil,
                                        custom_fields: nil, owner_user_id: nil)
    marked = 0
    candidates.select(:id, :last_name, :updated_at).find_each do |visitor|
      next unless visitor.last_name == ANONYMOUS

      marked += MigrationVisitor.where(id: visitor.id, anonymized_at: nil).update_all(anonymized_at: visitor.updated_at) # rubocop:disable Rails/SkipsModelValidations
    end
    say "#{marked} fiche(s) déjà anonymisée(s) marquée(s)"
    marked
  end
end
