# frozen_string_literal: true

# V2-2, V2-3, V2-4 : identification au kiosque par e-mail et salutation nominative.
# - `visitors.email_digest` : empreinte HMAC-SHA256 du courriel normalisé (Visitor.email_digest_for, clé dérivée de
#   secret_key_base par le générateur de clés de l'application, aucun nouveau secret), le courriel restant chiffré de
#   façon non déterministe ; index (entité, empreinte) ; rétro-remplie ici pour les fiches existantes.
# - `visitors.salutation` : civilité, liste fermée (ms, mr) ou vide, jamais devinée.
# - Champ standard facultatif « salutation » ajouté à chaque type de visiteur existant, en tête du formulaire.
# Réversible : la descente retire les champs « salutation » des types, puis les deux colonnes.
class AddEmailDigestAndSalutationToVisitors < ActiveRecord::Migration[8.1]
  # Modèles propres à la migration : indépendants des évolutions des modèles (portée d'entité, rappels).
  class MigrationVisitor < ActiveRecord::Base
    self.table_name = "visitors"
    encrypts :email
  end

  class MigrationFormField < ActiveRecord::Base
    self.table_name = "form_fields"
  end

  SALUTATION_FIELD = {
    kind: "list", requirement: "optional",
    label_i18n: { "fr" => "Civilité", "de" => "Anrede", "en" => "Title" },
    options: [ { "value" => "ms", "label_i18n" => { "fr" => "Madame", "de" => "Frau", "en" => "Ms" } },
               { "value" => "mr", "label_i18n" => { "fr" => "Monsieur", "de" => "Herr", "en" => "Mr" } } ]
  }.freeze

  def up
    add_column :visitors, :email_digest, :string, limit: 64
    add_column :visitors, :salutation, :string, limit: 2
    add_index :visitors, %i[tenant_id email_digest]
    backfill_email_digests!
    add_salutation_fields!
  end

  def down
    # Champs « salutation » retirés ; les autres champs de chaque type remontent d'un rang (état d'avant la migration).
    MigrationFormField.where(key: "salutation").pluck(:visitor_type_id).each do |type_id|
      MigrationFormField.where(visitor_type_id: type_id, key: "salutation").delete_all
      MigrationFormField.where(visitor_type_id: type_id).where("position > 0").update_all("position = position - 1") # rubocop:disable Rails/SkipsModelValidations
    end
    remove_index :visitors, %i[tenant_id email_digest]
    remove_column :visitors, :salutation
    remove_column :visitors, :email_digest
  end

  # Rend le nombre de fiches rétro-remplies.
  def backfill_email_digests!
    MigrationVisitor.reset_column_information
    filled = 0
    MigrationVisitor.where.not(email: nil).select(:id, :email).find_each do |visitor|
      digest = Visitor.email_digest_for(visitor.email)
      next if digest.nil?

      filled += MigrationVisitor.where(id: visitor.id).update_all(email_digest: digest) # rubocop:disable Rails/SkipsModelValidations
    end
    say "#{filled} empreinte(s) d'e-mail calculée(s)"
    filled
  end

  # Chaque type existant reçoit le champ, en tête (les autres champs descendent d'un rang).
  def add_salutation_fields!
    MigrationFormField.reset_column_information
    now = Time.current
    type_ids = select_values("SELECT id FROM visitor_types").map(&:to_i)
    type_ids.each do |type_id|
      next if MigrationFormField.exists?(visitor_type_id: type_id, key: "salutation")

      tenant_id = select_value("SELECT tenant_id FROM visitor_types WHERE id = #{type_id.to_i}")
      MigrationFormField.where(visitor_type_id: type_id).update_all("position = position + 1") # rubocop:disable Rails/SkipsModelValidations
      MigrationFormField.create!(SALUTATION_FIELD.merge(tenant_id: tenant_id, visitor_type_id: type_id, key: "salutation", position: 0,
                                                        created_at: now, updated_at: now))
    end
  end
end
