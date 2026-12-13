# frozen_string_literal: true

# Reprise des noms normalisés (lot du 11/12, alerte revue de code 14h46) : avant ce lot, toute lettre non latine disparaissait à
# la normalisation (SearchableByName.normalize_name), un nom grec, cyrillique, arabe ou chinois donnait un nom normalisé
# VIDE. Recalcule name_normalized, last_name_normalized et company_normalized de chaque fiche (visiteurs et liste de
# surveillance), entité par entité, et n'écrit QUE les fiches dont une valeur change (une fiche latine ne change pas :
# même valeur qu'avant, spec searchable_by_name_non_latin) ; les jetons de recherche d'un visiteur changé sont
# reconstruits. Idempotente : un second passage ne change rien. Rend { "Visitor" => n, "WatchlistEntry" => n }.
module NameNormalizationBackfill
  MODELS = [ Visitor, WatchlistEntry ].freeze
  FIELDS = %w[name_normalized last_name_normalized company_normalized].freeze

  module_function

  def run!
    changed = MODELS.to_h { |model| [ model.name, 0 ] }
    Tenant.find_each do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        MODELS.each { |model| changed[model.name] += renormalize(model) }
      end
    end
    changed
  end

  def renormalize(model)
    count = 0
    model.find_each do |record|
      record.assign_name_normalized
      updates = record.changes.slice(*FIELDS).transform_values(&:last)
      next if updates.empty?

      record.update_columns(updates) # rubocop:disable Rails/SkipsModelValidations -- valeurs dérivées seules, sans rappel ni horodatage
      VisitorSearchToken.rebuild!(record) if record.is_a?(Visitor)
      count += 1
    end
    count
  end
end
