# frozen_string_literal: true

module Authentication
  # Projette une personne de l'annuaire dans users et role_assignments (INT-01, ADM-09) :
  # profil mis à jour, rôles déduits des groupes via group_role_mappings de chaque entité,
  # attributions « ad_group » obsolètes retirées, attributions manuelles conservées.
  class DirectorySync
    # Login d'annuaire déjà porté par un compte d'une autre source (secours, connexion unique) : jamais rattaché ni
    # écrasé ; la personne est sautée (revue sécurité 0ddf6fc, LOW-5).
    class LoginTaken < StandardError; end

    # Création concurrente (deux arrivées simultanées pour un hôte encore inconnu, PERF-01) : la seconde reçoit une
    # erreur d'unicité ; elle relit alors par lecture verrouillante, qui voit la fiche validée par l'autre transaction
    # (une lecture ordinaire ne la verrait pas en REPEATABLE READ), et la met à jour au lieu de la recréer.
    def upsert(person, locking: false)
      scope = locking ? User.lock : User
      user = scope.find_by(ad_guid: person.guid) || relink_by_login(person, scope)
      raise LoginTaken, "login porté par un compte d'une autre source" if user.nil? && User.where(login: person.login.to_s.downcase).where.not(source: "ldap").exists?

      user ||= User.new(ad_guid: person.guid, login: person.login)
      user.assign_attributes(login: person.login, name: person.name, email: person.email, department: person.department,
                             phone: person.phone, active: person.active, source: "ldap", last_synced_at: Time.current)
      user.manager = person.manager_login.present? ? User.find_by(login: person.manager_login) : nil
      user.save!
      sync_roles(user, person)
      user
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
      # RecordNotUnique : index unique (transactions distinctes) ; RecordInvalid : validation d'unicité qui voit déjà
      # la fiche. Toute autre invalidité est relevée.
      raise if locking
      raise if e.is_a?(ActiveRecord::RecordInvalid) && !(e.record.errors.of_kind?(:login, :taken) || e.record.errors.of_kind?(:ad_guid, :taken))

      upsert(person, locking: true)
    end

    def sync_roles(user, person)
      CrossTenant::Membership.mappings_for_groups(person.groups).group_by(&:tenant).each do |tenant, mappings|
        ActsAsTenant.with_tenant(tenant) do
          wanted = mappings.index_by(&:role_id)
          existing = RoleAssignment.where(user: user, source: "ad_group").index_by(&:role_id)
          wanted.each do |role_id, mapping|
            if (assignment = existing[role_id])
              # Même rôle déjà déduit d'un autre groupe (autre DN, autre annuaire) : on suit le groupe courant
              # au lieu de laisser revoke_stale retirer le rôle que la personne détient toujours.
              assignment.update!(ad_group_dn: mapping.group_dn) unless person.member_of?(assignment.ad_group_dn)
            else
              begin
                RoleAssignment.create!(user: user, role_id: role_id, source: "ad_group", ad_group_dn: mapping.group_dn)
              rescue ActiveRecord::RecordNotUnique
                next # attribution créée au même instant par une connexion ou une arrivée concurrente (PERF-01)
              end
              Seuil::Audit.record("role.granted", actor: "directory", subject: user, after: { "role_id" => role_id, "group" => mapping.display_dn })
            end
          end
        end
      end
      revoke_stale(user, person)
    end

    private

    # L'identité d'annuaire est l'objectGUID/entryUUID (ADR-0007). Si aucun utilisateur ne porte ce GUID mais
    # qu'un utilisateur d'annuaire porte déjà ce login (compte de démonstration seedé avec un GUID fictif, ou
    # compte recréé dans l'AD), l'annuaire réel fait foi : la fiche est rattachée au nouveau GUID et l'opération
    # est journalisée. Un compte local de secours n'est jamais rattaché (il est traité avant l'annuaire).
    def relink_by_login(person, scope = User)
      user = scope.find_by(login: person.login, source: "ldap")
      return nil if user.nil?

      previous = user.ad_guid
      user.update!(ad_guid: person.guid)
      Seuil::Audit.record("user.relinked", actor: "directory", tenant: nil, subject: user,
                                           before: { "ad_guid" => previous }, after: { "ad_guid" => person.guid })
      user
    end

    # Attributions déduites d'un groupe que la personne n'a plus (toutes entités où elle a des rôles).
    def revoke_stale(user, person)
      CrossTenant::Membership.ad_group_assignments(user).group_by(&:tenant).each do |tenant, assignments|
        ActsAsTenant.with_tenant(tenant) do
          assignments.each do |assignment|
            next if person.member_of?(assignment.ad_group_dn)

            assignment.destroy!
            Seuil::Audit.record("role.revoked", actor: "directory", subject: user,
                                                before: { "role_id" => assignment.role_id, "group" => assignment.ad_group_dn })
          end
        end
      end
    end
  end
end
