# frozen_string_literal: true

module Seuil
  # Permissions fines (CDC §4.1), groupées en rôles intégrés. Les politiques Pundit s'appuient sur elles.
  module Permissions
    SETTINGS_MANAGE   = "settings.manage"     # sites, kiosques, champs, règlements
    ROLES_MANAGE      = "roles.manage"
    AUDIT_READ_ALL    = "audit.read_all"
    AUDIT_READ_OWN    = "audit.read_own"
    VISITS_READ_ALL   = "visits.read_all"
    VISITS_READ_OWN   = "visits.read_own"
    VISITS_CREATE_ANY = "visits.create_any"   # pré-enregistrer pour tout hôte
    VISITS_CREATE_OWN = "visits.create_own"   # pré-enregistrer pour soi
    VISITORS_READ_ALL = "visitors.read_all"   # carnet global en lecture : carnets personnels des hôtes compris (VIS-10, ADR-0024)
    BADGES_MANAGE     = "badges.manage"
    PRESENCE_READ_ALL = "presence.read_all"   # « qui est sur site »
    PRESENCE_READ_OWN = "presence.read_own"   # ses visiteurs
    EVACUATION_MANAGE = "evacuation.manage"   # lancer, faire l'appel
    WATCHLIST_MANAGE  = "watchlist.manage"
    EXPORT_ALL        = "export.all"
    EXPORT_PRESENCE   = "export.presence"
    EXPORT_EMERGENCY  = "export.emergency"
    STATS_READ        = "stats.read"
    REGISTRY_READ_SITE = "registry.read_site" # registre de toutes les entités du site (REC-01)
    PRIVACY_MANAGE    = "privacy.manage"      # droit d'accès et d'effacement d'une personne (RGPD-04)
    VISITS_APPROVE    = "visits.approve"      # approuver une visite avant l'invitation (VIS-16), en plus du responsable de l'hôte

    ALL = constants.map { |c| const_get(c) }.grep(String).freeze

    BUILT_IN_ROLES = {
      # VIS-10 : « global en lecture pour la réception » seulement ; l'administrateur ne lit pas les carnets
      # personnels des hôtes (ADR-0024).
      "admin" => ALL - [ VISITORS_READ_ALL ],
      "reception" => [ VISITS_READ_ALL, VISITS_READ_OWN, VISITS_CREATE_ANY, VISITORS_READ_ALL, BADGES_MANAGE, PRESENCE_READ_ALL,
                       EVACUATION_MANAGE, EXPORT_PRESENCE, REGISTRY_READ_SITE ],
      "security" => [ AUDIT_READ_OWN, VISITS_READ_ALL, VISITS_READ_OWN, PRESENCE_READ_ALL, EVACUATION_MANAGE,
                      WATCHLIST_MANAGE, EXPORT_EMERGENCY ],
      "host" => [ VISITS_READ_OWN, VISITS_CREATE_OWN, PRESENCE_READ_OWN ]
    }.freeze

    BUILT_IN_ROLE_NAMES = {
      "admin" => { "fr" => "Administrateur", "de" => "Administrator", "en" => "Administrator" },
      "reception" => { "fr" => "Réceptionniste", "de" => "Empfang", "en" => "Receptionist" },
      "security" => { "fr" => "Sécurité", "de" => "Sicherheit", "en" => "Security" },
      "host" => { "fr" => "Hôte", "de" => "Gastgeber", "en" => "Host" }
    }.freeze

    module_function

    # Crée ou met à jour les rôles intégrés (idempotent ; appelé par les seeds et au démarrage des tests).
    def install_built_in_roles!
      BUILT_IN_ROLES.map do |key, permissions|
        role = Role.built_in.find_or_initialize_by(key: key)
        role.update!(name_i18n: BUILT_IN_ROLE_NAMES.fetch(key), permissions: permissions)
        role
      end
    end
  end
end
