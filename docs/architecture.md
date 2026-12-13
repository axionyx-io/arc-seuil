# Architecture d'Arc Seuil (lot 0)

Une application Rails 8.1, une base MySQL 8.4, trois applications Vue 3. Les iPad n'exécutent aucun client
lourd : le kiosque est une page web installée (PWA) verrouillée par Accès guidé. Seuls les adaptateurs parlent
aux systèmes internes.

```
 iPad (PWA /kiosk)   Poste d'accueil, hôtes (/app)   Intranet, outils (/api/v1)   Visiteur (/visit/:token)
        │ jeton d'appareil        │ session AD/LDAP ou secours      │ jeton Bearer        │ lien signé
        ▼                         ▼                                 ▼                     ▼
 ┌──────────────────────────────── Rails 8.1 (Puma) ────────────────────────────────────────────┐
 │ KioskApp::*        App::* (Pundit)        Api::V1::*             Guest::*                    │
 │        └──────────────── Current (entité, acteur, requête) · acts_as_tenant ─────────────┘  │
 │ Modèles (31 tables, chiffrement AR, public_id)      Seuil::Audit (ajout seul, chaîne)        │
 │ Seuil::Adapters : annuaire · contrôle d'accès · Wi-Fi · impression · SMS · messagerie · intranet │
 │ Solid Queue (jobs porteurs de l'entité) · Solid Cache · Solid Cable                           │
 └───────────────────────────────────────────┬──────────────────────────────────────────────────┘
                                             ▼
                               MySQL 8.4 (4 schémas) · fichiers chiffrés (disque)
```

## Espaces (ADR-0009)

| Espace | Qui | Authentification | Rendu |
|---|---|---|---|
| `/kiosk` | tablette d'un site | cookie signé limité à `/kiosk`, jeton d'appareil en empreinte, activation par code | Vue `kiosk.ts` |
| `/app` | admin, réception, sécurité, hôte | session (LDAP ou compte de secours TOTP), entité choisie, Pundit | pages de connexion serveur + Vue `app.ts` |
| `/api/v1` | intégrations | `Authorization: Bearer`, jeton par entité, portées | JSON, OpenAPI sur `/api/docs` |
| `/visit/:token` | visiteur | lien signé, usage limité, expiration | Vue `visit.ts` |

## Multi-entités (ADR-0003)

`tenant_id` sur chaque table métier, `acts_as_tenant` avec `require_tenant`. Tables globales : `tenants`,
`sites`, `kiosks`, `users` ; tables techniques à `tenant_id` non scopées (liste blanche de
`spec/isolation/structure_spec.rb`) : `roles`, `sessions`, `site_tenants`, `audit_anchors`. Lectures inter-entités uniquement par
`CrossTenant::{Authentication, Membership, AuditTrail, SiteRegistry}` et `KioskApp::SiteScope` (cop RuboCop).
Preuve : `spec/isolation` (y compris un parcours de toutes les routes avec les identifiants d'une autre entité).

## Modèle de données (ADR-0004, ADR-0005)

Diagramme généré : [`docs/erd.mmd`](erd.mmd) (Mermaid, contrôlé en CI). Objet central : `Visit` (hôte, site,
type, visiteurs via `visit_visitors`). Champs personnels chiffrés (`encrypts`), `name_normalized` chiffré de façon
déterministe pour la recherche stricte, fichiers chiffrés (AES-256-GCM) via `ActiveStorage::Service::EncryptedDiskService`.

## Sécurité

- Journal d'audit en ajout seul : triggers MySQL + chaîne d'empreintes (`bin/rails seuil:audit:verify`), ADR-0006.
- CSP stricte avec nonce, HTTPS/HSTS en production, cookies HttpOnly/Secure, Rack::Attack (ADR-0007, ADR-0009).
- Brakeman, bundler-audit, npm audit à chaque `bin/ci`.
- Journaux JSON sans donnée personnelle (ADR-0017).
- Copie hors ligne de la liste d'urgence (URG-05, DISP-03, Q-L2-9) : PDF chiffré par la page
  (`lib/emergency_offline.ts`) en AES-GCM avec une clé **générée par la page** (WebCrypto, `extractable: false`),
  gardée en IndexedDB (`seuil-offline`) comme objet CryptoKey, jamais exportée ni écrite dans un cookie ou un stockage
  lisible. Le serveur ne pose qu'un **marqueur sans secret**, cookie `seuil_offline_id` (HMAC de la session et de
  l'entité, étiquette propre, chemin `/app`, expirant avec la session), qui rattache la clé à la session : marqueur
  absent ou différent (déconnexion, expiration, changement d'entité, autre session) → copies et clé effacées par la
  page, par la page de repli et par la page de connexion. Échéance de la copie et marqueur en AAD. Le service worker
  de `/app` (cache `seuil-app-offline-v3`, v2 purgé) ne garde que la page de repli. **Limite qui reste par nature** :
  un script exécuté sur le même site peut UTILISER la clé tant qu'elle est là, jamais la copier.
  - **Passage de minuit et horloge du poste (28/11/2026)**, complément factuel, sans changement de décision. La règle
    G5 PC3 est **gardée** (décision du 28/11, 20h42) : une copie vaut 8 h au plus et **jamais au-delà de la
    fin de journée du site**. Échéance donnée par le serveur (`X-Seuil-Offline-Expires-At`, avec l'heure de génération
    `X-Seuil-Generated-At`, toutes deux en millisecondes). La page relit la liste toutes les 15 min au plus, 1 min avant
    l'échéance la plus proche, et, pour la copie bornée à la fin de journée, 250 ms après son échéance (puis chaque
    seconde, 1 min au plus, tant que le serveur n'a pas changé de jour) : `nextDelay`. Réseau présent, il reste
    **environ 250 ms sans copie valable à minuit** (heure du site), trou **accepté** par la même décision (page en ligne
    = liste vivante). Horloge du poste neutralisée (`localDeadline`) : la page range la durée de vie donnée par le
    serveur (échéance − génération) comptée depuis l'heure du poste avant la requête ; l'échéance rangée, authentifiée
    en AAD comme avant, n'est jamais plus tardive que celle du serveur. Un poste en avance garde sa copie valable ; un
    poste en retard ne la sert pas au-delà de l'échéance du serveur. Preuves : `emergency_offline.spec.ts` (Vitest) et
    `spec/system/reception/emergency_offline_spec.rb` (23:58 → 00:00:30, poste à ±9 h, serveur et page à la même
    heure). Vérification sur un poste : [exploitation](exploitation.md#copie-hors-ligne-de-la-liste-durgence--vérifier-un-poste).

## Code

```
app/adapters/seuil/adapters/<domaine>/{base,fake,<réel>}.rb   interfaces et implémentations
app/controllers/{app,kiosk_app,api/v1,guest}/                 quatre espaces
app/models/, app/models/cross_tenant/, app/models/concerns/   modèles, accès inter-entités, HasPublicId, TenantScoped
app/policies/                                                 Pundit (matrice §4.1)
app/services/authentication/                                  connexion, synchronisation annuaire, TOTP
app/frontend/{entrypoints,lib,locales,kiosk,app,visit}/       Vue 3 + TypeScript
lib/seuil/{permissions,audit,version,json_log_formatter}.rb   permissions, audit, version, journaux
lib/rubocop/cop/seuil/                                        cops de sécurité
spec/isolation/                                               preuve d'isolation des entités
docker/{openldap,mysql}/, compose.yaml, Dockerfile            pile Docker
docs/adr/                                                     décisions d'architecture
```
