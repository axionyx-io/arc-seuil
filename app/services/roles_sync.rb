# frozen_string_literal: true

# Rôles intégrés tenus à jour hors des seeds (revue cdc_baf3297_vis16, MEDIUM ; G5 Axionyx du 14/11 12h11) : une
# permission ajoutée au code (ex. visits.approve, VIS-16) doit atteindre la ligne `roles` d'une installation existante,
# sinon AuthContext et VisitApproval (qui lisent la base) l'ignorent. Crée les rôles intégrés absents ; AJOUTE les
# permissions manquantes aux rôles INTÉGRÉS seulement (tenant_id NULL) ; ne retire jamais rien ; ne touche jamais un rôle
# propre à une entité. Idempotent ; chaque ajout est journalisé (roles.synced, chaîne globale).
module RolesSync
  module_function

  def run!(actor: "console")
    added = {}
    Seuil::Permissions::BUILT_IN_ROLES.each do |key, permissions|
      role = Role.built_in.find_by(key: key)
      if role.nil?
        Role.create!(key: key, tenant: nil, name_i18n: Seuil::Permissions::BUILT_IN_ROLE_NAMES.fetch(key), permissions: permissions)
        added[key] = permissions
        next
      end
      missing = permissions - Array(role.permissions)
      next if missing.empty?

      # Sans revalider la ligne : une permission retirée du code depuis y reste (jamais de retrait) et ferait échouer
      # Role#permissions_known, donc chaque db:prepare.
      role.update_columns(permissions: Array(role.permissions) + missing, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      added[key] = missing
    end
    Seuil::Audit.record("roles.synced", actor: actor, tenant: nil, after: { "added" => added }) if added.any?
    added
  end
end
