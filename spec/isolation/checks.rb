# frozen_string_literal: true

# Vérifications réutilisables par scoping_spec (sous Acme) et par le méta-test (sans portée) :
# chacune retourne la liste des fuites constatées, vide si tout est isolé.
module IsolationChecks
  module_function

  # Lectures sous l'entité Acme : rien de Globex ne doit être visible.
  def leaks_for(model, entry, canary)
    leaks = []
    leaks << "count inclut Globex" if model.where(id: [ entry.acme.id, entry.globex.id ]).count != 1
    leaks << "find(id Globex) réussit" if (model.find(entry.globex.id) rescue nil) # rubocop:disable Style/RescueModifier
    if model.include?(HasPublicId)
      leaks << "find_by(public_id Globex) réussit" if model.find_by(public_id: entry.globex.public_id)
    end
    leaks << "canari Globex dans la sérialisation" if model.all.to_json.include?(canary)
    leaks << "ligne Globex dans all" if model.all.pluck(:id).include?(entry.globex.id)
    leaks
  end
end
