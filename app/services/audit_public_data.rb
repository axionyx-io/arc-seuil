# frozen_string_literal: true

# Détail d'un évènement tel que le rendent l'API du Journal et son export : AUCUN id séquentiel (G5 finale
# d'Axionyx du 28/11, 22h49 : « role_id » : 5 dans la réponse JSON de /app/audit_events). Un rôle cité par son id est
# remplacé par son nom (comme à l'écran) ; tout autre entier « *_id » est omis. Le journal stocké, scellé, reste inchangé.
class AuditPublicData
  def initialize(tenant)
    @tenant = tenant
    @roles = {}
  end

  def call(data)
    case data
    when Hash
      data.each_with_object({}) do |(key, value), out|
        if key.to_s.end_with?("_id") && value.is_a?(Integer)
          name = key == "role_id" ? role_name(value) : nil
          out[key] = name if name
        else
          out[key] = call(value)
        end
      end
    when Array then data.map { |item| call(item) }
    else data
    end
  end

  private

  def role_name(id)
    @roles.fetch(id) { @roles[id] = Role.where(tenant_id: [ nil, @tenant&.id ]).find_by(id: id)&.name }
  end
end
