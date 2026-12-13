# Conformité sécurité (CDC §7.2, SECU-01 à SECU-10)

Revue ligne par ligne du lot 3 (branche `lot3/secu-revue-zap`) : chaque exigence, sa mise en œuvre et sa preuve
automatisée. Les preuves tournent dans `bin/ci`, sauf mention contraire. L'analyse ZAP et sa méthode sont décrites dans
la section SECU-07.

| ID | Exigence (CDC) | Mise en œuvre | Preuve |
|---|---|---|---|
| SECU-01 | Données personnelles sensibles chiffrées au repos | Chiffrement Active Record (`encrypts`) des noms, e-mails, téléphones, sociétés, réponses de formulaire, notifications, liste de surveillance, accès Wi-Fi, journal ; recherche par empreinte normalisée (`name_normalized`). Fichiers (signatures, photos, logos, plans) chiffrés AES-256-GCM par le service `EncryptedDisk` (ADR-0005) | `spec/models/visitor_spec.rb`, `check_in_spec.rb`, `user_spec.rb`, `spec/lib/active_storage/service/encrypted_disk_service_spec.rb` ; `seuil:restore:verify` déchiffre un échantillon de chaque modèle chiffré |
| SECU-02 | HTTPS (TLS 1.2 min.), HSTS, CSP stricte, cookies Secure et HttpOnly | `force_ssl`, HSTS d'un an, hôtes autorisés (`SEUIL_HOST`) ; TLS 1.2 minimum au proxy (`docs/installation.md`). CSP sans script ni style en ligne hors développement (nonce pour les scripts), `frame-ancestors 'none'` ; fichiers publics et réponses hors contrôleur sous CSP stricte, styles des pages statiques par empreinte SHA-256 (`lib/seuil/static_headers.rb`). Cookies de session et d'appareil HttpOnly, SameSite, Secure en HTTPS. Violations de la CSP collectées (`report-uri /csp-reports`, journal assaini sans jeton ni requête, débit limité). Liens des e-mails sur `SEUIL_HOST` en HTTPS (G5 B14 : un reste de gabarit les envoyait vers example.com) | `spec/security/production_config_spec.rb` (configuration de production réelle), `spec/security/headers_and_cookies_spec.rb`, `spec/system/csp_violations_spec.rb` (CSP imposée, 20 vues, kiosque, lien visiteur, contrôle négatif), `spec/security/csp_reports_spec.rb` |
| SECU-03 | Back-office après authentification AD/LDAP ; compte de secours 2FA | Session LDAP/AD ou compte local avec TOTP ; toute route `/app` exige une session | `spec/requests/app/sessions_spec.rb`, `spec/services/authentication/login_spec.rb`, `spec/system/app_login_spec.rb` ; recette AD (rapports versés à la recette d'Axionyx) |
| SECU-04 | Isolation stricte des entités, tests dédiés | `acts_as_tenant` sur toute table métier, lectures inter-entités seulement par `CrossTenant::*` (cop `Seuil/NoWithoutTenant`) | `spec/isolation/*` (toutes les routes et canaux appelés avec des identifiants de l'autre entité), `spec/lib/rubocop/cop/seuil/no_without_tenant_spec.rb` ; charge mixte sans fuite (`spec/perf/load_spec.rb`) |
| SECU-05 | Kiosque cloisonné : `/kiosk`, jeton d'appareil révocable, aucun lien vers le back-office, aucune liste de visiteurs | Espace `KioskApp::*`, cookie d'appareil HttpOnly limité à `/kiosk`, révocation, noms masqués côté serveur | `spec/requests/kiosk/kiosk_spec.rb`, `spec/models/kiosk_spec.rb`, `spec/security/headers_and_cookies_spec.rb` |
| SECU-06 | Journal d'audit inaltérable des actions sensibles | Ajout seul (triggers), chaîne d'empreintes et ancres, écriture sous verrou de chaîne (correctif SECU-06 du lot 3), catalogue fermé d'actions | `spec/models/audit_event_spec.rb`, `spec/lib/seuil/audit_record_deferred_spec.rb`, `spec/perf/seuil/audit_record_concurrence_spec.rb`, `spec/requests/app/audit_events_spec.rb` ; `seuil:audit:verify` |
| SECU-07 | Top 10 OWASP ; Brakeman, bundler-audit, npm audit à chaque build | Étapes de `bin/ci` : Brakeman (`--exit-on-warn`), bundler-audit, `npm audit --audit-level=moderate` ; en-têtes de protection (nosniff, COOP, CORP, Permissions-Policy, Referrer-Policy) ; analyse OWASP ZAP (`script/security/zap.sh`) | `bin/ci` ; rapport ZAP de la recette (un dossier de la recette d'Axionyx, voir plus bas) |
| SECU-08 | Limitation du débit : connexion, API, kiosque | Rack::Attack : connexion par identifiant et par adresse, TOTP, API par jeton, activation, recherches et arrivées au kiosque par appareil, routes sensibles du back-office et du lien visiteur | `spec/security/rate_limits_spec.rb` ; limites fines prouvées avec leur fonction (`spec/requests/app/sessions_spec.rb`, `kiosk/qr_spec.rb`, `kiosk/signatures_spec.rb`…) |
| SECU-09 | Liens par e-mail signés, à usage limité, avec expiration | `VisitLink` : jeton signé (`message_verifier(:visit_link)`), finalité, expiration, révocation, débit limité | `spec/models/visit_link_spec.rb`, `spec/requests/guest/links_spec.rb`, `spec/system/visit_link_spec.rb` |
| SECU-10 | Test d'intrusion avant chaque version majeure | **Ouvert, prérequis de la 1.0** : commandé par Axionyx (Q-L3-12) ; note de périmètre dans `docs/securite/test-intrusion.md` ; instance locale `seuil-pentest` et sa remise (`pentest.sh`, kit d'Axionyx hors dépôt public, comptes par rôle et par entité, bornes, jetons, liens, vérifiés par `pentest.sh verify`) ; matrice des routes `docs/securite/matrice-routes.md` | `spec/security/route_matrix_spec.rb` ; ZAP du lot 4 sur `seuil-pentest` (rapports versés à la recette d'Axionyx) ; rapport externe attendu, jamais présenté comme tenu sans lui |

## Exceptions nommées

Écarts délibérés à une règle de sécurité, chacun limité, motivé, accepté par écrit et prouvé par une spec. Toute
nouvelle exception s'ajoute ici avant sa fusion.

### EXC-01 : la liste d'urgence passe avant sa ligne d'audit (SECU-06, règle 4)

- **Règle** : toute action sensible, dont chaque export, est inscrite au journal d'audit (SECU-06).
- **Exception** : l'export de la liste d'urgence, qu'il s'agisse du PDF (URG-05, `export.created`) ou de la copie
  hors ligne (DISP-03, `emergency.offline_copy`), est servi **même si sa ligne d'audit ne peut pas s'écrire**. C'est le
  cas d'un disque plein, d'une base en lecture seule ou d'un verrou de chaîne : c'est la sécurité des personnes pendant
  une évacuation qui prime. Le contrôle des droits (`evacuation.manage` ou `export.emergency`), lui, ne change pas.
- **Périmètre** : `App::EmergencyController#record_export` seulement. Aucune autre action n'est concernée.
- **Trace de repli** : une ligne `audit.write_failed` au journal JSON (sortie standard). Elle porte l'action, le site et
  le compte par leurs identifiants publics, le nombre de lignes et la classe d'erreur, sans aucune donnée personnelle.
  Ces lignes sont rapprochées après la panne ([guide d'exploitation](../exploitation.md#rapprocher-les-auditwrite_failed)).
- **Accord** : revue finale du 14/11/2026 sur `e457334` ; confirmation d'Axionyx à consigner à la recette.
- **Preuve** : `spec/requests/resilience/internal_outage_spec.rb` (PDF servi, échec journalisé sans donnée personnelle ;
  base en lecture seule : liste servie en JSON, en PDF et en copie hors ligne).

## SECU-07 : analyse OWASP ZAP

`script/security/zap.sh` lance l'application en mode **production** (ressources construites, CSP et en-têtes de
production) dans un conteneur jetable, sur les données de démonstration. Il enchaîne ensuite :
- une **analyse de référence** de ZAP (`zap-baseline`, exploration classique et AJAX, règles passives seulement, sans
  attaque) sur `/app`, `/kiosk`, `/visit` et `/api/v1` ;
- une **analyse authentifiée** avec le cookie de session d'un administrateur de démonstration.

Résultats et écarts acceptés : rapports ZAP versés à la recette d'Axionyx. Écarts acceptés par
conception :
- le cookie `seuil_offline_id` n'est pas HttpOnly : la page et la page de repli hors ligne doivent le lire pour
  reconnaître la session qui a rangé la copie de la liste d'urgence. Depuis le 28/11, il ne
  porte qu'un **marqueur sans secret** (HMAC de la session et de l'entité), jamais une clé : la clé de la copie est
  générée par la page, non extractible, et gardée en IndexedDB. Il est Secure, SameSite=Strict, limité au chemin
  `/app`. L'ancien cookie `seuil_offline_key` (clé lisible par script, lot 2) est effacé. Limite par nature : un
  script exécuté sur le même site peut utiliser la clé tant qu'elle est là, jamais la copier ;
- pas de `Cross-Origin-Embedder-Policy` : aucune ressource d'une autre origine n'est chargée, COOP et CORP sont posés ;
  COEP ne protégerait que le partage de mémoire, inutilisé ;
- « ZAP is Out of Date » : version épinglée volontairement (`zaproxy/zap-stable:2.16.1`), pour des résultats
  reproductibles.

## SECU-07 : dépendances (02/11/2026)

- À la reprise du 02/11, `bundler-audit` a signalé des avis publiés après le 24/10 sur `rack` 3.2.7 (dont un HIGH) et
  `addressable` 2.9.0. Les deux gemmes sont passées en 3.2.8 et 2.9.2 ; résultat : « No vulnerabilities found ». C'est
  le rôle de l'étape de `bin/ci` : un avis nouveau bloque le build.
- `npm audit` signalait des avis **modérés** sur `glob` et `minimatch` (outils de développement et de test seulement :
  `@vue/test-utils` → `js-beautify`, `typescript-eslint`) ; observation de l'audit de recette du 17/11, traitée :
  `npm audit fix` (typescript-eslint 8.73, minimatch 11.0.9 dans typescript-estree) et, dans package.json, des
  `overrides` limités au sous-arbre de `js-beautify` (glob 14.0.6, minimatch 11.0.9) ; résultat : « found 0
  vulnerabilities », y compris les outils de développement. `bin/ci` bloque désormais dès un avis **modéré**
  (`--audit-level=moderate`).

## Connexion unique (INT-09) : découverte des domaines, risque accepté (14/11/2026 02h44)

La page de connexion dit qu'une adresse n'a pas de connexion unique, ou part vers le fournisseur : on peut savoir qu'un
domaine utilise Arc Seuil (revue sécurité 0ddf6fc, LOW-2), comme Microsoft le révèle déjà par sa propre découverte de
domaine. **Accepté**, à la condition vérifiée par `spec/requests/app/sso_rate_limits_spec.rb` : le départ `POST /app/sso`
passe par les MÊMES limites que la connexion (`config/initializers/rack_attack.rb`) : 30 demandes / 15 min par adresse
IP (`app/sso/ip`, comme `app/login/ip`) et 5 / 15 min par adresse e-mail (`app/sso/email`, comme `app/login/login`),
remises à zéro par une connexion réussie ; les retours du fournisseur ont leur propre garde-fou (`app/sso/return/ip`,
60 / min). Aucune donnée d'entité n'est révélée (ni nom, ni fournisseur). À revoir si Axionyx juge la découverte sensible
pour l'édition Cloud.

## Liste de surveillance partagée (SEC-04) : décisions d'Axionyx du 16/11/2026 19h21

Trois décisions sur le partage de la liste entre les entités d'un même site (`CrossTenant::WatchlistShare`, à double
accord, contrôlé à l'arrivée seulement) :

1. **Activer ou couper le partage exige `settings.manage` ET `watchlist.manage`** (revues review_3bd8560 et
   review_3f1293b, LOW) : un rôle personnalisé « réglages » sans la gestion de la liste ne peut plus exposer la liste
   aux entités voisines (`SitePolicy#share_watchlist?`, 403 ; la case est grisée à l'écran). Le formulaire qui renvoie
   la même valeur n'est pas un changement. Preuve : `spec/requests/app/admin/watchlist_share_decisions_spec.rb`.
2. **Le partage ne signale que les personnes interdites**, jamais les VIP de l'entité voisine (review_3f1293b, LOW-3) :
   seules les entrées `banned` d'une liste partenaire sont comparées. Les VIP restent visibles et signalés dans leur
   propre entité. Preuve : même spec.
3. **Risque résiduel accepté tel quel, rien à coder** (revue secu_3bd8560) : à l'arrivée, une personne d'une entité
   voisine peut, à la borne (arrivée sans rendez-vous) ou au poste d'accueil, saisir des noms pour savoir s'ils sont
   interdits chez l'autre entité. Ce sondage coûte une présence physique et un passage enregistré par essai (visible au
   registre et sur la liste d'urgence), et laisse une ligne `watchlist_share.consulted` dans le journal d'audit de
   l'entité dont la liste est lue. Depuis la décision 2, il ne peut plus révéler qu'une interdiction, jamais un VIP.
   Aucun plafond de contrôles partagés n'est posé ; à revoir si une entité constate un usage abusif dans son journal.
