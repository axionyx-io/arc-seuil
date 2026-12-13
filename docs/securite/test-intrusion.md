# Test d'intrusion de la version 1.0 (SECU-10) : note de périmètre

SECU-10 exige un test d'intrusion avant chaque version majeure. C'est un **critère de sortie du lot 3** (Q-L3-12),
repris au lot 4 (plan, vague 0) : Axionyx choisit et commande le prestataire ; le développement fournit cette note,
l'instance `seuil-pentest` et sa remise, la matrice des routes, les rapports ZAP et les revues G5. Le
critère reste **ouvert** tant que le rapport du prestataire n'est pas reçu, et il n'est jamais présenté comme tenu sans
lui.

## Cible

- Instance dédiée **`seuil-pentest`**, isolée comme la démo : projet compose propre (base MySQL, annuaire LDAP,
  stockage, secrets et sous-réseau à elle), application en **mode production** (`RAILS_ENV=production`, ressources
  Vite construites, CSP et en-têtes de production), code monté en lecture seule (`compose.production.yaml`). Elle
  porte les données de démonstration Acme SA et Globex SA et aucune donnée réelle (CDC §10.3). Messagerie : Mailpit
  interne, aucun e-mail ne sort ; adaptateurs factices pour tout le reste.
- **Locale seulement** : elle n'écoute que sur `127.0.0.1:3980` de l'hôte (ni nginx, ni nom public). L'ouverture au
  prestataire (tunnel ou proxy TLS 1.2+ selon `docs/installation.md`, section « Production ») se décide avec Axionyx,
  au moment du test, et n'est jamais faite sans son accord. En local, HTTPS n'est pas servi (`SEUIL_FORCE_SSL=false`) :
  HSTS, redirection et cookies `Secure` sont prouvés par `spec/security/production_config_spec.rb` et
  `spec/security/headers_and_cookies_spec.rb`, et sont à vérifier sur l'installation ouverte au prestataire.
- Version : **le commit de fin du lot 4** (la v1.0.0-rc.1 du lot 3 ne porte pas les surfaces du tableau en fin de
  note). Son SHA est écrit dans `/data/seuil-pentest/REF` à l'installation et en tête de la remise ; il est indiqué au
  prestataire au moment du test. Une nouvelle version testée : `pentest.sh upgrade <ref>`, puis `build`, `up` et `reset`
  (annuaire et secrets de l'instance gardés, données et remise refaites).

### Monter l'instance et la remise (`pentest.sh`, kit d'Axionyx hors dépôt public)

| Étape | Commande | Effet |
|---|---|---|
| 1 | `pentest.sh install <ref>` | extrait `<ref>` dans `/data/seuil-pentest/app`, génère son `.env` (secrets neufs), l'annuaire (un compte par rôle et par entité, mots de passe aléatoires hachés) et fige l'image |
| 2 | `pentest.sh build` puis `pentest.sh up` | ressources de production, puis services (`web`, `jobs`, `mysql`, `openldap`, `mailpit`) |
| 3 | `pentest.sh prepare` | schéma, données Acme/Globex (`db:seed`), puis `bin/rails seuil:pentest:prepare` (garde `SEUIL_PENTEST=1`, entités `acme` et `globex` seules) : compte de secours avec TOTP, trois bornes et leurs codes, un jeton d'API par entité, une visite de test par entité et ses liens signés ; chaque émission journalisée (acteur « console ») |
| 4 | `pentest.sh verify` | rejoue chaque accès promis, comme un navigateur : 8 connexions et leurs droits, secours + TOTP, activation de chaque borne (une seule fois), API avec et sans jeton, `/up/jobs`, liens ; puis re-émet les codes |
| 5 | `pentest.sh zap` | ZAP de référence et authentifié (voir « Déjà fourni ») ; refuse un rapport qui contiendrait un secret du kit |
| — | `pentest.sh visites` | refait les visites de test : liens signés valables toute la fenêtre de test (`SEUIL_PENTEST_DAYS`, 10 jours par défaut), QR d'arrivée d'une visite du jour (le kiosque ne l'accepte que ce jour-là) |
| — | `pentest.sh remise-chiffree <age1…>` | chiffre la remise pour la clé publique age du prestataire (`REMISE.md.age`) et affiche son empreinte, à confirmer de vive voix ; avec `secrets/prestataire.age`, la remise est chiffrée d'office, sans clair |
| — | `pentest.sh fin` | fin de campagne : instance arrêtée, remise détruite (`shred`) ; la campagne suivante repart de `reset` |
| — | `pentest.sh codes` | nouveaux codes d'activation (15 min) ; **désactive** une borne déjà activée avec l'ancien code |
| — | (limite) | `/kiosk/activate` est limité à 10 essais par minute et par adresse (Rack::Attack) : `verify` en consomme 6 et `zap` 6 ; attendre une minute entre deux passages, sinon la troisième borne est refusée (429) — c'est la protection attendue |
| — | `pentest.sh reset` | bases et stockage neufs, puis `prepare` (nouveaux secrets de la remise) |

La remise au prestataire est `/data/seuil-pentest/secrets/REMISE.md` (droits 600, jamais dans un dépôt). Elle n'est
transmise que chiffrée pour la clé publique age du prestataire (`pentest.sh remise-chiffree`, même outil que les
sauvegardes, ADR-0026), par Axionyx, et détruite en fin de campagne (`pentest.sh fin`). **`shred` n'est pas garanti**
sur ce disque (système de fichiers journalisé, SSD) : une remise en clair doit donc vivre le moins possible. Dès que la
clé du prestataire est connue, la déposer dans `secrets/prestataire.age` (une ligne `age1…`) : `prepare`, `codes` et
`visites` n'écrivent alors plus que `REMISE.md.age`, chiffrée en mémoire, sans aucun clair sur le disque. Sans cette
clé, `REMISE.md` est écrit en clair (600) avec un avertissement, à chiffrer aussitôt. Les secrets de travail de
l'instance (`kit.json`, `accounts.yml`, `app/.env`) restent en clair (600, dossier 700), comme le `.env` d'une
installation, sur une instance locale qui n'est jamais exposée. ZAP tourne sous l'uid de
l'exploitant, dans un dossier en 700 ; ses fichiers d'authentification (600) sont retirés même sur une fin anormale.

## Périmètre

| Espace | Entrée | Comptes ou jetons fournis (remise) |
|---|---|---|
| Back-office | `/app` | un compte d'annuaire par rôle et par entité : `pt.<acme\|globex>.<admin\|reception\|security\|host>` (8) ; un compte local de secours avec TOTP (`pentest.secours`, administrateur d'Acme SA) |
| Kiosque | `/kiosk` | trois codes d'activation : une borne d'Acme seule, une de Globex seule, une du hall partagé par les deux entités |
| API | `/api/v1` (OpenAPI : `/api/docs`) | un jeton en lecture par entité (30 jours) |
| Lien visiteur | `/visit/:token` | une visite de test par entité : liens de signature, de questionnaire et d'annulation (3 usages chacun), QR d'arrivée |
| Temps réel | `/cable` (WebSocket) | sessions ci-dessus (cookie de session ou de borne) |
| Supervision | `/up`, `/up/jobs` | jeton d'exploitation de l'instance (`SEUIL_OPS_TOKEN`) |

Hors périmètre : l'annuaire de l'entreprise, le contrôle d'accès Exos, la messagerie, le Wi-Fi et l'intranet ; ils
sont remplacés par leurs adaptateurs factices. Sont aussi exclus le système hôte, le proxy, le déni de service
volumétrique et l'ingénierie sociale.

## Points à éprouver en priorité

1. **Isolation des entités** (SECU-04) : lire ou modifier une donnée d'une autre entité par l'interface, l'API, le
   kiosque, le lien visiteur ou le WebSocket, y compris sur le site partagé.
2. **Contournement d'autorisation** entre rôles (ADM-09, liste de surveillance réservée, journal).
3. **Kiosque** (SECU-05) : réutilisation ou vol du jeton d'appareil, accès au back-office, énumération de visiteurs ou
   d'hôtes, QR forgés ou rejoués.
4. **Liens signés** (SECU-09) : falsification, rejeu, usage au-delà de l'expiration.
5. **Authentification** (SECU-03, SECU-08) : force brute, contournement du TOTP, fixation de session.
6. **Journal d'audit** (SECU-06) : effacement ou altération par l'application.
7. **Fichiers déposés** : logos, plans, règlements PDF, import CSV/XLSX.

## Déjà fourni par le développement

- `docs/securite/conformite.md` : tableau SECU-01 à SECU-10, avec la preuve automatisée de chacune.
- **Matrice des routes** `docs/securite/matrice-routes.md` : chaque route du back-office, la permission qui l'ouvre et,
  pour chacun des quatre rôles intégrés, l'attendu (ouvert ou refusé) et le statut observé. Elle est tirée de
  `spec/security/route_matrix.yml` et prouvée par `spec/security/route_matrix_spec.rb` (dans `bin/ci`) : l'attendu est
  déduit des permissions des rôles, jamais de la réponse ; chaque permission est aussi éprouvée seule (rôle
  personnalisé) ; sans session, sans jeton ni appareil, aucune route des quatre espaces ne s'ouvre. L'isolation entre
  entités, route par route, est prouvée à part (`spec/isolation/routes_spec.rb`, SECU-04).
- Rapports OWASP ZAP : lot 3 (rapports versés à la recette d'Axionyx) et **lot 4 rejoué sur l'instance `seuil-pentest`**
  (un dossier de la recette d'Axionyx, version `efbfec4`, puis un dossier de la recette d'Axionyx, version `1533855`
  après la vague 3, puis un dossier de la recette d'Axionyx, version `073823d` avec INT-09, puis **recette finale** un dossier de la recette d'Axionyx, version de gel `9c03b31d`, 13 analyses, rejouée sur la tête de recette `291724ad` dans un dossier de la recette d'Axionyx après puma 8.0.3 et la garde des secrets de production) : référence sans session (depuis la recette finale, y compris le lien de pass Wallet inconnu et la page d'enregistrement sans contact sans jeton, 410), puis authentifiée sous chacun des quatre rôles, une borne activée, un
  jeton d'API et un lien visiteur ; 0 alerte haute, 0 moyenne à chaque passage (alertes basses acceptées, détail dans
  chaque LISEZMOI). À rejouer par `pentest.sh upgrade <ref>` puis `zap` sur le commit final du lot 4. Avant tout
  versement : `python3 -I zap_redact.py <dossier brut> <dossier versé> secrets/kit.json
  secrets/accounts.yml` (liens signés et QR remplacés, refus d'écrire un fichier qui contiendrait encore un secret du
  kit), puis `python3 -I zap_count.py <dossier versé>` (une ligne par analyse ; échec si une
  analyse manque, une alerte haute ou moyenne apparaît, ou une alerte basse hors de la liste acceptée).
- Revues G5 de chaque branche des lots 3 et 4 et leurs contre-revues (journaux des lots 3 et 4, tenus par Axionyx).

## Attendu du prestataire

Un rapport daté, avec la version testée et, pour chaque constat, sa gravité (CVSS), la manière de le reproduire et sa
correction. Une faille **critique** bloque la version 1.0. Ses corrections sont rejouées puis vérifiées par le
prestataire.

## Après le rapport : traitement des constats

Chaque constat du rapport devient une branche `fix/pentest-<numéro du constat>`, traitée de la gravité la plus haute
à la plus basse. Elle porte une spec qui rejoue l'attaque décrite et échoue avant la correction (contrôle négatif),
puis la correction. Elle passe par la revue finale avant fusion, et le prestataire refait le test. Les constats et
leur suite sont consignés dans `docs/securite/constats-test-intrusion.md` : numéro, gravité CVSS, branche, spec,
date du contre-test. SECU-10 n'est tenu que lorsque plus aucun constat critique ou haut n'est ouvert.

## Version suivante (lot 4) : surfaces nouvelles à inclure

SECU-10 vaut « avant chaque version majeure ». Les surfaces ajoutées au lot 4 entrent dans le périmètre du test
suivant, et le développement les ajoute ici au fil des vagues (plan du lot 4) :

| Surface | Vague | Point à éprouver |
|---|---|---|
| Contrôle des contrats d'interface (`bin/contract-check`) | 0 | aucun secret dans le rapport ; confirmation impossible contre le simulateur |
| Plafond de taille des requêtes (`Seuil::BodyLimit`) | 1 | **Constat connu (G5 du 13/11, LOW)** : le plafond lit `Content-Length` ; une requête en `Transfer-Encoding: chunked` n'en porte pas et passe ce contrôle. Le vrai plafond est celui du proxy TLS (`client_max_body_size`, docs/installation.md) : à vérifier sur l'installation testée |
| Questionnaire de pré-visite (`/visit/:token/questionnaire`, VIS-13) | 2 | téléversement public par lien : types et tailles, débit par jeton et par adresse, chiffrement au repos |
| Photo du visiteur (KIO-11) et vidéo des consignes (KIO-12) | 1 | métadonnées retirées, consentement, accès réservé à la réception ; vidéo servie par plages d'octets |
| Webhooks sortants (`/app/admin/webhooks`, INT-08) | 2 | **SSRF** : l'administrateur d'une entité choisit l'URL appelée par le serveur. Garde à éprouver : HTTPS seul, aucun identifiant dans l'URL, résolution DNS à l'enregistrement et à chaque envoi avec connexion sur l'adresse vérifiée (anti-rebond DNS), adresses normalisées (IPv4 dans une IPv6), refus du bouclage, du lien local (métadonnées 169.254.169.254), des plages réservées et NAT64, adresses privées refusées par défaut (`SEUIL_WEBHOOKS_ALLOW_PRIVATE` jamais en Cloud), aucune redirection suivie, corps de réponse jamais gardé. Signature HMAC horodatée ; charge sans donnée personnelle |
| Assistant d'un hôte (NOT-05) | 2 | élévation horizontale : un assistant ne voit que les visites des hôtes qui lui délèguent, perd tout à son retrait ou à son départ de l'entité ; aucune autre permission |
| Rapport post-évacuation (`/app/evacuations/:id/report`, URG-06) | 3 | lecture inter-entités d'un site partagé (`CrossTenant::Emergency`) réservée à `evacuation.manage` ; le PDF ne nomme que les non pointés de l'entité qui le lit, les autres sont seulement comptés |
| Colis à l'accueil (`/app/parcels`, OPT-01) | 6 | téléversement de la photo de l'étiquette (type lu sur les octets, 5 Mo, ré-encodée sans métadonnées), signature de remise (PNG décodé et réécrit), photo et signature servies à la seule réception (`no-store`, journalisées) ; destinataire choisi dans l'annuaire de l'entité seulement ; e-mails vers des collaborateurs de l'entité uniquement |
| Connexion unique OIDC et SAML (`/app/sso`, `/app/sso/callback`, `/app/sso/saml/*`, `/app/admin/sso_provider`, INT-09) | 4 | rejeu et falsification du `state`, du `nonce` et du `RelayState` ; réponse SAML non signée, signée par une autre clé ou d'une autre entité ; identité d'un domaine non prouvé (DNS TXT `_arc-seuil.<domaine>`) ; compte désactivé dans l'annuaire ; fixation de session au retour. Régler le fournisseur exige `roles.manage` et toutes les permissions sauf `visitors.read_all` (exception de l'ADR-0024) : **point de conception à éprouver**, qui choisit le fournisseur peut se connecter sous le compte d'une réceptionniste et lire les carnets, ce qui n'est fermé que par la preuve DNS du domaine. Arbitrage du 14/11 : risque accepté et nommé (ADR, guide d'administration), sans changement de permission, avec détection à quatre yeux a posteriori (événement d'audit et e-mail aux autres administrateurs quand le fournisseur change, livré à part par l'auteur d'INT-09) ; décision finale d'Axionyx le 16/11. À éprouver : que la détection part bien à chaque changement |
| Présence des employés (`/kiosk/employee_presences`, `/app/employee_presence`, OPT-02) | 6 | QR personnel signé (finalité « employee ») et révocable, refus neutre (révoqué, échu, autre entité, employé parti, site non activé) ; un employé ne pointe que lui-même ; liste d'urgence et appel avec le périmètre d'entités des visiteurs ; purge des marques d'appel d'une autre entité limitée aux présences purgées (CrossTenant::Emergency) |
| Pass visiteur Wallet (`/visit/wallet/:token/apple|google`, OPT-03) | 6 | lien signé de finalité « wallet » jusqu'à l'échéance du QR, 410 neutre comme tout lien visiteur inconnu ; pass sans identifiant en clair (numéro de série HMAC) ni donnée du visiteur ; signature PKCS #7 et JWT RS256 ; clés privées hors dépôt (variables SEUIL_WALLET_*) ; lien non révocable (sans ligne en base) mais l'état de la visite et de la participation est relu à chaque appel ; 10 appels par heure et par jeton, 10 par minute et par adresse |


## Constats du développement en montant le kit (13/11)

- **`GET /app/kiosks` sans autorisation explicite** (corrigé) : la liste des bornes sautait la vérification Pundit et
  rendait 200 à tout rôle (liste de bornes vide, mais noms des sites de l'entité). Elle exige désormais
  `settings.manage` (403), comme le reste du paramétrage ; trouvé par la matrice des routes.
- **`visits.create_any` seul ne suffit pas à modifier une visite d'autrui** (par conception, consigné dans la
  matrice) : la visite est d'abord cherchée dans la portée de lecture ; un rôle personnalisé qui n'aurait que
  `visits.create_any` crée pour tout hôte mais ne modifie, n'annule ni ne réinvite que ce qu'il voit (404 sinon).
  Aucun rôle intégré n'est concerné (la réception a aussi `visits.read_all`).
