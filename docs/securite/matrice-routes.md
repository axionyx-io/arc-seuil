# Matrice des routes du back-office : rôle × attendu (SECU-10)

Tirée de `spec/security/route_matrix.yml` par `spec/security/route_matrix_spec.rb` (`SEUIL_MATRIX_DOC=1`).
Attendu déduit des permissions des rôles intégrés (`lib/seuil/permissions.rb`) ; entre parenthèses, le statut
HTTP observé sur un enregistrement de l'entité de l'appelant. « refusé » = 403, ou 404 quand la ressource est
hors de la portée du rôle (on ne dit pas qu'elle existe). Comptes : admin = `b.keller` (admin + host) ; reception = `a.martin` (reception + host) ; security = `c.rossi` (security) ; host = `d.favre` (host).
Sans session, toute route du back-office renvoie à la connexion (302) ; voir aussi la section des autres espaces.
Les routes `public` (connexion, service worker) et la déconnexion ne figurent pas dans la boucle des rôles.
Chaque permission est en outre éprouvée seule (rôle personnalisé d'une permission ajouté à un hôte) : elle ouvre
exactement les routes qui la citent. Contrôle de fraîcheur dans `bin/ci` : ce fichier doit être celui que la spec
produit.

| Route | Permission (une suffit ; « et » : toutes) | admin | reception | security | host |
|---|---|---|---|---|---|
| `GET /app/session/new` | public | — | — | — | — |
| `POST /app/session` | public | — | — | — | — |
| `DELETE /app/session` | session | — | — | — | — |
| `GET /app/session/otp` | public | — | — | — | — |
| `POST /app/session/verify_otp` | public | — | — | — | — |
| `GET /app/session/enroll` | public | — | — | — | — |
| `POST /app/session/confirm_enrollment` | public | — | — | — | — |
| `GET /app/tenant_selections` | session | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `POST /app/tenant_selections` | session | ouvert (302) | ouvert (302) | ouvert (302) | ouvert (302) |
| `GET /app/service-worker` | public | — | — | — | — |
| `GET /app` | session | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `GET /app/context` | session | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `GET /app/kiosks` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/kiosks` | settings.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `PATCH /app/kiosks/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PUT /app/kiosks/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/kiosks/:id/activation_code` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/kiosks/:id/revoke` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/api_tokens` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/api_tokens` | settings.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/api_tokens/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/visits` | visits.read_all ou visits.read_own | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `GET /app/visits/new` | visits.create_any ou visits.create_own | ouvert (200) | ouvert (200) | refusé (403) | ouvert (200) |
| `POST /app/visits` | visits.create_any ou visits.create_own | ouvert (422) | ouvert (422) | refusé (403) | ouvert (422) |
| `GET /app/visits/:id` | visits.read_all | ouvert (200) | ouvert (200) | ouvert (200) | refusé (404) |
| `GET /app/visits/:id/documents/:document_id` | visits.read_all | ouvert (200) | ouvert (200) | ouvert (200) | refusé (404) |
| `PATCH /app/visits/:id` | visits.create_any et visits.read_all | ouvert (200) | ouvert (200) | refusé (403) | refusé (404) |
| `PUT /app/visits/:id` | visits.create_any et visits.read_all | ouvert (200) | ouvert (200) | refusé (403) | refusé (404) |
| `DELETE /app/visits/:id` | visits.create_any et visits.read_all | ouvert (200) | ouvert (200) | refusé (403) | refusé (404) |
| `POST /app/visits/:id/invitation` | visits.create_any et visits.read_all | ouvert (200) | ouvert (200) | refusé (403) | refusé (404) |
| `POST /app/visits/:id/visitor_link` | visits.create_any et visits.read_all | ouvert (200) | ouvert (200) | refusé (403) | refusé (404) |
| `POST /app/visits/import` | visits.create_any ou visits.create_own | ouvert (422) | ouvert (422) | refusé (403) | ouvert (422) |
| `GET /app/visits/import_template` | visits.create_any ou visits.create_own | ouvert (200) | ouvert (200) | refusé (403) | ouvert (200) |
| `GET /app/hosts` | visits.create_any | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `GET /app/preferences` | visits.read_all ou visits.read_own | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `PATCH /app/preferences` | visits.read_all ou visits.read_own | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `PUT /app/preferences` | visits.read_all ou visits.read_own | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `GET /app/preferences/colleagues` | visits.read_all ou visits.read_own | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `GET /app/visitors` | visitors.read_all ou visits.create_any ou visits.create_own | ouvert (200) | ouvert (200) | refusé (403) | ouvert (200) |
| `GET /app/visitor_corrections` | visitors.read_all ou visits.create_any ou visits.create_own | ouvert (200) | ouvert (200) | refusé (403) | ouvert (200) |
| `POST /app/visitor_corrections/:id/apply` | visits.create_any | ouvert (200) | ouvert (200) | refusé (404) | refusé (404) |
| `POST /app/visitor_corrections/:id/ignore` | visits.create_any | ouvert (204) | ouvert (204) | refusé (404) | refusé (404) |
| `GET /app/visitors/:id` | visitors.read_all ou visits.create_any | ouvert (200) | ouvert (200) | refusé (404) | refusé (404) |
| `DELETE /app/visitors/:id/sms_consent` | visitors.read_all ou visits.create_any | ouvert (200) | ouvert (200) | refusé (404) | refusé (404) |
| `PATCH /app/visitors/:id` | visits.create_any | ouvert (200) | ouvert (200) | refusé (404) | refusé (404) |
| `PUT /app/visitors/:id` | visits.create_any | ouvert (200) | ouvert (200) | refusé (404) | refusé (404) |
| `POST /app/visitors/import` | visits.create_any ou visits.create_own | ouvert (422) | ouvert (422) | refusé (403) | ouvert (422) |
| `GET /app/visitors/import_template` | visits.create_any ou visits.create_own | ouvert (200) | ouvert (200) | refusé (403) | ouvert (200) |
| `GET /app/watchlist` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `POST /app/watchlist` | watchlist.manage | ouvert (201) | refusé (404) | ouvert (201) | refusé (404) |
| `GET /app/watchlist/:id` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `PATCH /app/watchlist/:id` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `PUT /app/watchlist/:id` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `DELETE /app/watchlist/:id` | watchlist.manage | ouvert (204) | refusé (404) | ouvert (204) | refusé (404) |
| `POST /app/watchlist/:id/review` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `GET /app/watchlist_alerts` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `GET /app/watchlist_alerts/:id` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `POST /app/watchlist_alerts/:id/clear` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `POST /app/watchlist_alerts/:id/confirm` | watchlist.manage | ouvert (200) | refusé (404) | ouvert (200) | refusé (404) |
| `GET /app/statistics` | stats.read | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/statistics/contractors` | stats.read | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/audit_events` | audit.read_all ou audit.read_own | ouvert (200) | refusé (403) | ouvert (200) | refusé (403) |
| `GET /app/audit_events/verification` | audit.read_all | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/registry` | visits.read_all ou registry.read_site | ouvert (200) | ouvert (200) | ouvert (200) | refusé (403) |
| `GET /app/registry/paper` | visits.read_all ou registry.read_site | ouvert (200) | ouvert (200) | ouvert (200) | refusé (403) |
| `GET /app/presence` | presence.read_all ou presence.read_own | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `GET /app/emergency` | evacuation.manage | ouvert (200) | ouvert (200) | ouvert (200) | refusé (403) |
| `POST /app/evacuations` | evacuation.manage | ouvert (409) | ouvert (409) | ouvert (409) | refusé (403) |
| `GET /app/scheduled_exports` | stats.read | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/scheduled_exports` | stats.read | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/scheduled_exports/:id` | stats.read | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/scheduled_exports/:id/send_now` | stats.read | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/export_links` | stats.read | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/approvals` | session | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `POST /app/approvals/:id/approve` | visits.approve | ouvert (409) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/approvals/:id/refuse` | visits.approve | ouvert (409) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/invitations` | visits.create_any ou visits.create_own | ouvert (200) | ouvert (200) | refusé (403) | ouvert (200) |
| `GET /app/invitations/:id` | visits.create_any ou visits.create_own | ouvert (404) | ouvert (404) | refusé (403) | ouvert (404) |
| `POST /app/invitations/:id/dismiss` | visits.create_any ou visits.create_own | ouvert (404) | ouvert (404) | refusé (403) | ouvert (404) |
| `PATCH /app/evacuations/:id/end` | evacuation.manage | ouvert (200) | ouvert (200) | ouvert (200) | refusé (404) |
| `GET /app/evacuations/:id/report` | evacuation.manage | ouvert (200) | ouvert (200) | ouvert (200) | refusé (404) |
| `POST /app/evacuations/:id/sms` | evacuation.manage | ouvert (200) | ouvert (200) | ouvert (200) | refusé (404) |
| `GET /app/evacuations/:evacuation_id/roll_call` | evacuation.manage | ouvert (200) | ouvert (200) | ouvert (200) | refusé (404) |
| `POST /app/evacuations/:evacuation_id/roll_call/marks` | evacuation.manage | ouvert (422) | ouvert (422) | ouvert (422) | refusé (404) |
| `DELETE /app/evacuations/:evacuation_id/roll_call/marks/:check_in` | evacuation.manage | ouvert (409) | ouvert (409) | ouvert (409) | refusé (404) |
| `GET /app/check_ins/new` | badges.manage | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `POST /app/check_ins` | badges.manage | ouvert (400) | ouvert (400) | refusé (403) | refusé (403) |
| `POST /app/check_ins/:id/departure` | badges.manage | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `PATCH /app/check_ins/:id/badge_number` | badges.manage | ouvert (422) | ouvert (422) | refusé (403) | refusé (403) |
| `GET /app/check_ins/:id/label` | badges.manage | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `GET /app/check_ins/:id/wifi` | badges.manage | ouvert (404) | ouvert (404) | refusé (403) | refusé (403) |
| `GET /app/check_ins/:id/photo` | badges.manage | ouvert (404) | ouvert (404) | refusé (403) | refusé (403) |
| `POST /app/check_ins/:check_in_id/badge` | badges.manage | ouvert (422) | ouvert (422) | refusé (403) | refusé (403) |
| `DELETE /app/check_ins/:check_in_id/badge` | badges.manage | ouvert (202) | ouvert (202) | refusé (403) | refusé (403) |
| `GET /app/admin/tenant` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PATCH /app/admin/tenant` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/tenant` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/directory_sync` | roles.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/directory_sync` | roles.manage | ouvert (202) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/integrations` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/demo_invitations` | settings.manage | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `PATCH /app/admin/demo_outage` | settings.manage | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/demo_outage` | settings.manage | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/webhooks` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/webhooks` | settings.manage | ouvert (422) | refusé (403) | refusé (403) | refusé (403) |
| `PATCH /app/admin/webhooks/:id` | settings.manage | ouvert (422) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/webhooks/:id` | settings.manage | ouvert (422) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/webhooks/:id` | settings.manage | ouvert (204) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/webhooks/:id/check_signature` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/notifications` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/sites` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/sites` | settings.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/sites/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PATCH /app/admin/sites/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PUT /app/admin/sites/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `DELETE /app/admin/sites/:id` | settings.manage | ouvert (422) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/kiosk_design_sessions` | settings.manage | ouvert (201) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/kiosk_releases` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/kiosk_releases` | settings.manage | ouvert (201) | refusé (404) | refusé (404) | refusé (404) |
| `PATCH /app/admin/kiosk_releases/:id` | settings.manage | ouvert (409) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/kiosk_releases/:id` | settings.manage | ouvert (409) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/kiosk_releases/:id` | settings.manage | ouvert (409) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/kiosk_releases/:id/restore` | settings.manage | ouvert (409) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/kiosk_layout` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PATCH /app/admin/kiosk_layout` | settings.manage | ouvert (409) | refusé (404) | refusé (404) | refusé (404) |
| `PUT /app/admin/kiosk_layout` | settings.manage | ouvert (409) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/sites/:id/plan` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/sites/:id/theme_asset` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/sites/:id/wifi_passphrase` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/sites/:id/activate_wifi_passphrase` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/sites/:id/copy_settings` | settings.manage | ouvert (400) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/hosts` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/site_staff` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/site_staff` | settings.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `PATCH /app/admin/site_staff/:id` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/site_staff/:id` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/site_staff/:id` | settings.manage | ouvert (204) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/site_staff/import` | settings.manage | ouvert (422) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/site_staff/import_template` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/roles` | roles.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/roles` | roles.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `PATCH /app/admin/roles/:id` | roles.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/roles/:id` | roles.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/roles/:id` | roles.manage | ouvert (204) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/role_assignments` | roles.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/users/:user_id/roles/:id` | roles.manage | ouvert (422) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/users/:user_id/unlock` | roles.manage | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/users/:user_id/reset_two_factor` | roles.manage | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/group_role_mappings` | roles.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/group_role_mappings/:id` | roles.manage | ouvert (204) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/sso` | public | — | — | — | — |
| `GET /app/sso/callback` | public | — | — | — | — |
| `POST /app/sso/saml/acs` | public | — | — | — | — |
| `POST /app/sso/saml/finish` | public | — | — | — | — |
| `GET /app/admin/sso_provider` | roles.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PATCH /app/admin/sso_provider` | settings.manage et roles.manage et audit.read_all et audit.read_own et visits.read_all et visits.read_own et visits.create_any et visits.create_own et badges.manage et presence.read_all et presence.read_own et evacuation.manage et watchlist.manage et export.all et export.presence et export.emergency et stats.read et registry.read_site et privacy.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/sso_provider` | settings.manage et roles.manage et audit.read_all et audit.read_own et visits.read_all et visits.read_own et visits.create_any et visits.create_own et badges.manage et presence.read_all et presence.read_own et evacuation.manage et watchlist.manage et export.all et export.presence et export.emergency et stats.read et registry.read_site et privacy.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/sso_provider` | settings.manage et roles.manage et audit.read_all et audit.read_own et visits.read_all et visits.read_own et visits.create_any et visits.create_own et badges.manage et presence.read_all et presence.read_own et evacuation.manage et watchlist.manage et export.all et export.presence et export.emergency et stats.read et registry.read_site et privacy.manage | ouvert (204) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/sso_provider/refresh` | settings.manage et roles.manage et audit.read_all et audit.read_own et visits.read_all et visits.read_own et visits.create_any et visits.create_own et badges.manage et presence.read_all et presence.read_own et evacuation.manage et watchlist.manage et export.all et export.presence et export.emergency et stats.read et registry.read_site et privacy.manage | ouvert (202) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/sso_provider/domains` | settings.manage et roles.manage et audit.read_all et audit.read_own et visits.read_all et visits.read_own et visits.create_any et visits.create_own et badges.manage et presence.read_all et presence.read_own et evacuation.manage et watchlist.manage et export.all et export.presence et export.emergency et stats.read et registry.read_site et privacy.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/sso_provider/domains/:id/verify` | settings.manage et roles.manage et audit.read_all et audit.read_own et visits.read_all et visits.read_own et visits.create_any et visits.create_own et badges.manage et presence.read_all et presence.read_own et evacuation.manage et watchlist.manage et export.all et export.presence et export.emergency et stats.read et registry.read_site et privacy.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/sso_provider/domains/:id` | settings.manage et roles.manage et audit.read_all et audit.read_own et visits.read_all et visits.read_own et visits.create_any et visits.create_own et badges.manage et presence.read_all et presence.read_own et evacuation.manage et watchlist.manage et export.all et export.presence et export.emergency et stats.read et registry.read_site et privacy.manage | ouvert (204) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/previews` | settings.manage | ouvert (201) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/data_subjects` | privacy.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/data_subjects/:id/export` | privacy.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/data_subjects/:id` | privacy.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/retention_rules` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PATCH /app/admin/retention_rules/:data_type` | settings.manage | ouvert (400) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/retention_rules/:data_type` | settings.manage | ouvert (400) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/retention_rules/purge` | settings.manage | ouvert (202) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/email_templates` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/email_templates` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `DELETE /app/admin/email_templates` | settings.manage | ouvert (404) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/email_templates/preview` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/policies` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/policies` | settings.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/policies/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PATCH /app/admin/policies/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PUT /app/admin/policies/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/policies/:id/pdf` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/policies/:id/document` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/journeys` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `PUT /app/admin/journeys/:id/draft` | settings.manage | ouvert (422) | refusé (404) | refusé (404) | refusé (404) |
| `PATCH /app/admin/journeys/:id/draft` | settings.manage | ouvert (422) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/journeys/:id/validate` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/journeys/:id/versions` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/journeys/:id/versions/:version` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/journeys/:id/restore` | settings.manage | ouvert (404) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/policies/:id/restore` | settings.manage | ouvert (400) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/rich_text/assets` | settings.manage | ouvert (422) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/rich_text/assets/:id` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/rich_text/preview` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/visitor_types` | settings.manage | ouvert (200) | refusé (403) | refusé (403) | refusé (403) |
| `POST /app/admin/visitor_types` | settings.manage | ouvert (201) | refusé (403) | refusé (403) | refusé (403) |
| `GET /app/admin/visitor_types/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PATCH /app/admin/visitor_types/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PUT /app/admin/visitor_types/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `DELETE /app/admin/visitor_types/:id` | settings.manage | ouvert (204) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/visitor_types/:id/safety_video` | settings.manage | ouvert (422) | refusé (404) | refusé (404) | refusé (404) |
| `DELETE /app/admin/visitor_types/:id/safety_video` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/visitor_types/:id/duplicate` | settings.manage | ouvert (201) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/visitor_types/:id/apply_template` | settings.manage | ouvert (422) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/admin/visitor_types/:id/label_preview` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `POST /app/admin/visitor_types/:visitor_type_id/form_fields` | settings.manage | ouvert (201) | refusé (404) | refusé (404) | refusé (404) |
| `PATCH /app/admin/visitor_types/:visitor_type_id/form_fields/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `PUT /app/admin/visitor_types/:visitor_type_id/form_fields/:id` | settings.manage | ouvert (200) | refusé (404) | refusé (404) | refusé (404) |
| `DELETE /app/admin/visitor_types/:visitor_type_id/form_fields/:id` | settings.manage | ouvert (204) | refusé (404) | refusé (404) | refusé (404) |
| `GET /app/parcels` | badges.manage | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `GET /app/parcels/recipients` | badges.manage | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `POST /app/parcels` | badges.manage | ouvert (422) | ouvert (422) | refusé (403) | refusé (403) |
| `POST /app/parcels/:id/collect` | badges.manage | ouvert (422) | ouvert (422) | refusé (403) | refusé (403) |
| `POST /app/parcels/:id/return` | badges.manage | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `GET /app/parcels/:id/label_photo` | badges.manage | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `GET /app/parcels/:id/signature` | badges.manage | ouvert (200) | ouvert (200) | refusé (403) | refusé (403) |
| `GET /app/employee_presence` | session | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `POST /app/employee_presence/arrive` | session | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |
| `POST /app/employee_presence/leave` | session | ouvert (200) | ouvert (200) | ouvert (200) | ouvert (200) |

## Autres espaces, sans session ni jeton

| Espace | Sans authentification | Authentification attendue |
|---|---|---|
| `/api/v1/*` | 401 | jeton Bearer de l'entité (portée `read`) |
| `/kiosk/*` (hors activation, service worker) | 401 | cookie d'appareil `seuil_kiosk_device` (code d'activation) |
| `/visit/:token` | 410 (jeton inconnu ou falsifié : même réponse qu'un lien expiré) | lien signé émis pour la visite |
| `/visit/privacy/:id` | 404 (entité inconnue ou inactive) ; 200 pour une entité active | aucune : texte de confidentialité public (RGPD-03) |
| `/up/jobs` | 401 (404 si `SEUIL_OPS_TOKEN` absent) | `Authorization: Bearer <SEUIL_OPS_TOKEN>` |
