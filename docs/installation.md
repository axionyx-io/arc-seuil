# Installation d'Arc Seuil Community

Trois façons d'installer Arc Seuil, selon l'usage :

| Usage | Voie | Guide |
|---|---|---|
| **Production, recommandée** | `docker compose -f compose.community.yaml up -d`, puis l'**assistant d'installation** web (base, adresse publique, première entité, administrateur, messagerie). Secrets générés, aucune commande Rails | [Installation par l'assistant](installation-assistant.md) |
| Production, manuelle | Votre image ou Kamal, fichier `.env` tiré de `.env.production.example`, tâches `db:prepare` et `seuil:install` | [Production (Community)](#production-community) ci-dessous |
| Évaluation et développement | `bin/setup` puis `bin/dev`, données fictives Acme SA et Globex SA | [Développement et évaluation](#développement-et-évaluation-une-commande) ci-dessous |

Quelle que soit la voie, la [configuration](#configuration-env) des connecteurs (annuaire, contrôle d'accès, Wi-Fi,
SMS, messagerie…) se fait par les variables décrites ici. Avec l'assistant, elles s'ajoutent au fichier
`/config/seuil.env` du volume `seuil_config`, par le service `config`, puis on redémarre `web` et `jobs` :

```bash
docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set CLE=valeur [CLE=valeur…]
docker compose -f compose.community.yaml restart web jobs
```

Un secret (mot de passe, jeton, clé d'API, ou URL de webhook ou de flux qui porte sa signature : `SMTP_PASSWORD`,
`LDAP_BIND_PASSWORD`, `TEAMS_WORKFLOW_URL`, `SEUIL_INTRANET_WEBHOOK_URL`…) se donne TOUJOURS par l'entrée standard, jamais en argument. Tapé à la main, sans `-T` : la valeur est demandée, saisie
masquée :

```bash
docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set LDAP_BIND_PASSWORD
```

Depuis un script, avec `-T`, la valeur arrive par un tube ou un fichier (un fichier garde le secret en clair sur le
disque : effacez-le ensuite) :

```bash
docker compose -f compose.community.yaml run --rm --no-deps -T config bin/seuil-config set LDAP_BIND_PASSWORD < fichier
```

Une valeur vide est refusée pour un secret (pour le retirer : `unset`).

(liste des clés et détails : voir [Variables](installation-assistant.md#variables)). Avec
les deux autres voies, elles vont dans le fichier `.env` à la racine du dépôt. Pour mettre à jour une installation
par l'assistant : `git pull` puis `docker compose -f compose.community.yaml up -d`, qui reconstruit l'image à chaque
démarrage, depuis le cache.

## Prérequis

- Docker 24+ avec Compose v2 (Linux, macOS, Windows/WSL2). Aucun Ruby ni Node sur la machine.
- 2 Go de RAM libres, 5 Go de disque, les ports 3400 et 3401 libres (modifiables dans `.env`).

## Développement et évaluation (une commande)

```bash
git clone <dépôt> seuil && cd seuil
bin/setup
bin/dev
```

`bin/setup` fait le préflight et prépare `.env` avec des secrets aléatoires, les images, les dépendances, la base MySQL
et les données Acme/Globex ; `bin/dev` démarre Arc Seuil sur http://localhost:3400 : `/app` (b.keller /
acme-demo-password), `/kiosk`, `/api/docs`.

`bin/setup` crée `.env` en mode 600, lisible par son seul propriétaire ; un `.env` déjà présent et plus ouvert est
resserré en 600, avec le message « .env était lisible par d'autres comptes (<droits>) : resserré en 600, il porte
les secrets ».

Comptes de démonstration (annuaire factice `db/seeds/directory.yml`) : `b.keller` (admin Acme), `a.martin`
(réception Acme), `c.rossi` (sécurité), `d.favre` (hôte), `f.dubois` (admin Globex). Mots de passe
`acme-demo-password` / `globex-demo-password`. Courriels capturés sur http://localhost:3425 (Mailpit).

Commandes : `bin/dc bin/rails console`, `bin/dc bin/rspec`, `docker compose --profile ci run --rm ci` (CI
complète), `bin/setup --reset` (base recréée), `bin/setup --with-recette` (annuaire Samba AD de
recette, profil compose `recette`, `bin/recette-ad`).

## Configuration (`.env`)

| Variable | Rôle |
|---|---|
| `SECRET_KEY_BASE`, `ACTIVE_RECORD_ENCRYPTION_*`, `SEUIL_FILE_ENCRYPTION_KEY` | secrets générés par `bin/setup` ; à sauvegarder avec la base (sans eux les données chiffrées sont perdues). `SECRET_KEY_BASE` dérive aussi les clés des **jetons chiffrés** remis à la borne et au visiteur (QR d'arrivée, de sortie et d'employé, hôte choisi, aperçu de la borne, lien du pass : `Seuil::SealedToken`, AES-256-GCM, une clé par usage) : le changer invalide tous ces jetons en cours (renvoyer les invitations, réimprimer les QR d'employé), comme pour les jetons signés d'avant le 28/11/2026. Ces jetons signés (lisibles une fois décodés) restent lus jusqu'à leur échéance et **au plus jusqu'au 29/12/2026** (`Seuil::SealedToken::LEGACY_SIGNED_UNTIL`, 30 jours après la mise en ligne) : ensuite ils sont refusés comme un QR inconnu. Avant cette date, réimprimer les QR d'employé émis avant le 28/11/2026 (un an de validité) et renvoyer les invitations encore en cours |
| `MYSQL_ROOT_PASSWORD`, `SEUIL_DATABASE_USER/PASSWORD`, `SEUIL_DATABASE_ADMIN_USER/PASSWORD`, `DB_HOST` | base MySQL (compose ou externe) : compte applicatif (DML seulement) et compte de migration (DDL), voir ADR-0006 |
| `SEUIL_DIRECTORY_ADAPTER=ldap\|oidc\|none`, `LDAP_*` | annuaire (voir ci-dessous) ; `none` = aucun annuaire relié, seuls les comptes de secours se connectent |
| `SEUIL_*_ADAPTER` | contrôle d'accès, Wi-Fi, impression, SMS, messagerie, intranet, Teams. **En production, `fake` est refusé au démarrage pour tous les domaines** (un système simulé passerait pour réel, l'annuaire factice ouvrirait la connexion à des mots de passe publiés) ; sans réglage, annuaire, contrôle d'accès, intranet, SMS, Teams et boîte des invitations (mailbox) valent `none` (non relié, affiché comme tel). `fake` reste le défaut du `.env` de développement : en production, partez de `.env.production.example`, jamais de `.env.example` |
| `SEUIL_DEMO_MODE=1` | démonstration de vente seulement : seul cas où `fake` est permis en production ; bandeau « DÉMONSTRATION — données fictives » sur chaque écran ; refusé au démarrage (et à la création d'une entité) si une entité autre qu'Acme SA ou Globex SA existe |
| `SEUIL_DEMO_TOTP_SECRET` | démonstration seulement (`seuil:showcase`) : secret TOTP base32 (16 caractères au moins) commun aux comptes de démonstration de l'annuaire ; présent, les entités fictives exigent la double authentification (réglage activé au passage qui enrôle) ; un enrôlement existant n'est jamais réécrit ; absent, rien n'est activé |
| `SMTP_HOST`, `SMTP_PORT` | messagerie sortante |
| `SEUIL_BRAND` | nom affiché (le produit reste `seuil`) |
| `SEUIL_OPS_TOKEN` | jeton de la sonde `GET /up/jobs` (généré par `bin/setup` ; vide = sonde désactivée) |
| `SEUIL_BACKUP_AGE_RECIPIENT`, `SEUIL_BACKUP_SIGNING_KEY` | clé publique age et clé de signature des sauvegardes (`bin/backup`, voir `docs/exploitation.md`) |
| `SEUIL_DATABASE_NAME` | nom de la base principale (défaut `seuil_development` ou `seuil_production`) |

### Annuaire LDAP / Active Directory

```
SEUIL_DIRECTORY_ADAPTER=ldap
LDAP_HOST=dc1.exemple.local   LDAP_PORT=636   LDAP_TLS=simple_tls   LDAP_TLS_VERIFY=true   LDAP_CA_FILE=/chemin/ca.pem
LDAP_BASE_DN=DC=exemple,DC=local
LDAP_BIND_DN=CN=svc-seuil,OU=Services,DC=exemple,DC=local   LDAP_BIND_PASSWORD=…
LDAP_FLAVOR=active_directory        # ou openldap
```

Le compte de service n'a besoin que de la lecture. Les rôles se déduisent des groupes via les correspondances
groupe → rôle de chaque entité (`group_role_mappings`).

**Synchronisation (INT-01).** Toutes les heures (tâche `directory_sync` de `config/recurring.yml`, exécutée par
Solid Queue) et à la demande (écran « Annuaire » de l'administrateur, une demande par 5 minutes), Arc Seuil relit
tous les comptes de `LDAP_BASE_DN` qui passent `LDAP_USER_FILTER` : nom, e-mail, service, téléphone, responsable et
rôles par groupe. Un compte absent de l'annuaire, ou désactivé, est désactivé dans Arc Seuil et ses sessions sont
fermées ; les comptes de secours ne sont jamais touchés. La passe s'arrête sans rien écrire si l'annuaire ne répond
pas, renvoie une réponse incomplète (limite de taille ou de temps du serveur : prévoir la recherche paginée, active
par défaut sur Active Directory) ou ne renvoie aucun compte, et aussi si elle désactiverait plus de 20 % des comptes
actifs : l'administrateur vérifie l'annuaire puis force la synchronisation depuis le même écran. La passe étant
commune à toutes les entités, **forcer** n'est permis qu'à qui administre toutes les entités dont un compte à
désactiver détient un rôle, ou à un administrateur de la plateforme déclaré dans `.env` :
`SEUIL_PLATFORM_ADMINS=login1,login2`. Une demande manuelle est limitée à une par 5 minutes et par entité.
Chaque arrêt du garde-fou envoie un e-mail (une fois par jour et par entité, compteurs seulement) aux
administrateurs des entités touchées. Sur une petite installation (moins de 5 comptes actifs), un seul départ
dépasse 20 % : il attend donc toujours qu'un administrateur force la passe, et le compte du partant reste actif
d'ici là (désactivez-le aussi dans l'annuaire : il ne peut plus se connecter, la connexion passant par lui).
Restreignez `LDAP_USER_FILTER` aux collaborateurs concernés (par exemple une OU) sur un grand annuaire.

L'OpenLDAP de développement et de CI (profil `ldap`, `docker/openldap`) ne garde que ses **données** dans le volume
`seuil_openldap` : sa configuration est régénérée à chaque démarrage depuis `.env`, et les mots de passe du compte de
service et des comptes de démonstration y sont réalignés. Un conteneur recréé sur un volume déjà rempli reste donc sain,
même après un `.env` régénéré. `bin/openldap-recreate-check` le prouve sur un volume jetable (création, recréation,
changement de secrets ; `--upgrade-from <image>` pour un volume rempli par une ancienne image).

Son image porte une étiquette **propre au projet compose** (`seuil-openldap:<COMPOSE_PROJECT_NAME>`, sinon
`seuil-openldap:seuil`) : plusieurs worktrees sur une même machine ne se remplacent jamais l'image l'un l'autre, même
quand leurs branches n'ont pas le même `docker/openldap`. `bin/openldap-recreate-check --compose` vérifie cette étiquette,
puis construit l'image du projet et rejoue les mêmes contrôles dessus.

### Contrôle d'accès dormakaba Exos 9300 (INT-02)

```
SEUIL_ACCESS_CONTROL_ADAPTER=exos
EXOS_BASE_URL=https://exos.exemple.ch      EXOS_TENANT_ID=1     EXOS_PERSON_TYPE=Visitor     EXOS_TIMEOUT=10
EXOS_API_KEY=…   EXOS_USERNAME=…   EXOS_PASSWORD=…
EXOS_SIMULATOR=false                        # true seulement contre le simulateur fourni (seul cas où http:// est permis)
```

Puis, par site : « Contrôle d'accès » actif, marge après la fin prévue, profil du bâtiment ; par type de visiteur :
profil d'accès (badge automatique).

**Le contrat de l'API (`config/exos_contract.yml`, `verified: false`) est supposé tant que dormakaba n'a pas fourni
sa documentation** : chemins, méthodes HTTP, noms des champs, en-tête de la clé d'API et statut « actif » y sont
tous, et se corrigent sans toucher au code du connecteur. Ne l'activez pas en production avant d'avoir confirmé le
contrat sur votre Exos : `bin/dc bin/contract-check exos` rejoue le cycle complet (sonde, personne, badge émis puis
lu, retiré puis relu) et écrit un rapport sans secret dans `tmp/contract-check/` ; avec `--confirm`, il passe le
contrat à `verified: true`, seulement si chaque étape concorde, hors simulateur. La personne de contrôle « Contrôle
Contrat Seuil » reste dans Exos et se retire à la main. Sans connecteur réel, l'écran « Intégrations » dit que le
contrôle d'accès n'est pas relié, et la réception peut saisir un numéro de badge (réglage de l'entité).

Simulateur, pour un essai : `bundle exec rackup lib/seuil/exos_simulator.ru -p 3460`, puis
`EXOS_BASE_URL=http://localhost:3460 EXOS_API_KEY=sim-key EXOS_USERNAME=svc-seuil EXOS_PASSWORD=sim-password
EXOS_SIMULATOR=true`.

### Wi-Fi invité (INT-04, NOT-03)

Défaut `SEUIL_WIFI_ADAPTER=daily_passphrase` (Q2) : aucun contrôleur Wi-Fi n'est appelé. Pour chaque site,
l'administrateur saisit le nom du réseau invité (SSID) dans Administration → Sites. Il fait générer la **phrase du
jour** par Arc Seuil, la pose sur le réseau invité, puis l'active. Une phrase saisie à la main doit être non triviale
et différente des 10 précédentes. Elle est chiffrée en base, jamais journalisée, et ne vaut que pour la journée du
site. Limite : tous les visiteurs du jour partagent la même phrase, et elle ne peut pas être retirée au départ de l'un
d'eux. `SEUIL_WIFI_ADAPTER=fake` simule la remise, en développement seulement (refusé en production).

**Contrôleur UniFi** (`SEUIL_WIFI_ADAPTER=unifi`) : chaque arrivée reçoit son **propre bon d'accès** (hotspot voucher)
pour un seul appareil, valable pour la durée de la visite, créé par l'Integration API de l'application UniFi Network ;
l'e-mail donne le code et un QR `WIFI:` du réseau invité ouvert (le code se saisit sur le portail) ; le bon est
supprimé au départ (un appareil déjà connecté garde l'accès jusqu'à l'échéance du bon, limite du contrôleur). Réglages
dans `.env` : `UNIFI_BASE_URL` (HTTPS, adresse de la console), `UNIFI_API_KEY` (clé d'API de la console),
`UNIFI_SITE_ID`, `UNIFI_GUEST_SSID` (réseau invité avec portail et bons d'accès), `UNIFI_TIMEOUT`. Les chemins et noms
de champs de l'API sont dans `config/unifi_contract.yml`, **contrat à vérifier** sur la console du client
(`verified: false` : l'écran Intégrations dit « contrat NON vérifié ») ; il se corrige sans toucher au code.
Console UniFi à **certificat auto-signé** : ajouter le certificat de SON autorité au magasin de certificats du conteneur
(image construite avec ce certificat dans `/usr/local/share/ca-certificates/` puis `update-ca-certificates`) ; ne
jamais désactiver la vérification du certificat (l'adaptateur ne le permet pas).
Confirmation du contrat : `bin/dc bin/contract-check unifi` crée un bon de 15 minutes, le supprime, puis vérifie
qu'il n'existe plus, et écrit un rapport sans secret dans `tmp/contract-check/`. Avec `--confirm`, si tout concorde, le
contrat passe à `verified: true` (même outil pour Exos : `bin/dc bin/contract-check exos`, voir ci-dessus).

### Microsoft Teams (INT-10, NOT-06)

Défaut : `fake` (simulation) en développement et en test, `none` (non relié, rien n'est envoyé) en production, où
`SEUIL_TEAMS_ADAPTER=fake` est **refusé au démarrage** (un avis simulé passerait pour envoyé). Tant que Teams n'est pas
relié, l'option Teams de « Mes notifications » n'est pas proposée et un hôte qui l'avait choisie reçoit l'avis par
e-mail ; un message déjà en file échoue (« teams_unlinked ») et part par e-mail, jamais « envoyé ». **Teams réel** (`SEUIL_TEAMS_ADAPTER=workflow`, ou par entité dans
`tenants.settings`) : dans Teams, créez un flux **Workflows** « Quand une requête de webhook Teams est reçue » suivi de
« Publier une carte dans une conversation ou un canal » (publier en tant que bot Flow, conversation avec le destinataire
`recipient` du corps reçu), puis mettez l'URL du déclencheur dans `TEAMS_WORKFLOW_URL` (HTTPS, hôte
`*.logic.azure.com` ou `*.powerplatform.com` ; l'URL porte sa signature : c'est un secret). Les connecteurs Office 365
sont retirés par Microsoft ; Graph seul ne permet pas à une application sans bot d'écrire à un utilisateur. Le corps
envoyé est décrit dans `config/teams_contract.yml`, **contrat à vérifier** sur un tenant Microsoft 365 de test
(`verified: false` : l'écran Intégrations dit « contrat NON vérifié »). Le destinataire est l'adresse e-mail de
l'utilisateur dans l'annuaire (son UPN Microsoft 365). Le journal ne garde ni l'URL, ni le destinataire, ni le texte.
**Panne de Microsoft 365** : délai court (5 s, `TEAMS_TIMEOUT`), 3 essais en 1 minute, puis l'avis part **par e-mail**
à l'hôte (s'il ne l'a pas déjà reçu ainsi), journalisé ; l'accueil et la liste d'urgence ne dépendent jamais de Teams.

### Passerelle SMS (INT-12)

Défaut : `fake` (simulation) en développement et en test, `none` (non relié) en production, où
`SEUIL_SMS_ADAPTER=fake` est **refusé au démarrage**. Sans passerelle reliée, le rappel et l'accès Wi-Fi partent par
e-mail et un SMS déjà en file échoue (« sms_unlinked »), jamais « envoyé ». Le fournisseur n'est pas encore choisi (Q6).
**Passerelle réelle** (`SEUIL_SMS_ADAPTER=gateway`, ou par entité dans `tenants.settings`, `{"adapters": {"sms":
"gateway"}}`) : réglages dans `.env`, `SMS_GATEWAY_BASE_URL` (HTTPS), `SMS_GATEWAY_ACCOUNT` (identifiant du compte),
`SMS_GATEWAY_TOKEN` (jeton ou clé d'API), `SMS_GATEWAY_SENDER` (numéro ou nom d'expéditeur autorisé par le
fournisseur), `SMS_GATEWAY_DEFAULT_COUNTRY_CODE` (41 par défaut : un numéro saisi « 079 … » devient « +4179… »),
`SMS_GATEWAY_TIMEOUT`. Les chemins, champs, authentification et statuts du fournisseur sont dans
`config/sms_contract.yml` (par défaut l'API Messages de Twilio), **contrat à vérifier** (`verified: false` : l'écran
Intégrations dit « contrat NON vérifié ») ; un autre fournisseur se branche en réécrivant ce fichier. Les numéros
sont envoyés au format E.164 ; un SMS fait au plus 320 caractères ; le journal ne garde ni numéro ni texte.
**Anti-pompage** (fraude IRSF) : seuls les indicatifs de `SMS_ALLOWED_COUNTRY_CODES` reçoivent un SMS (par défaut
`41,423,33,49,39,43` : Suisse, Liechtenstein, France, Allemagne, Italie, Autriche ; réglable par entité dans
`tenants.settings`, `{"sms_country_codes": ["41"]}`) ; un autre numéro donne une notification refusée
(`country_not_allowed`), journalisée sans le numéro. Plafonds : 300 SMS par jour et par entité, et
`SMS_PLATFORM_DAILY_MAX` (1000 par défaut) pour toute l'installation, alerte d'évacuation comprise ; au-delà, l'envoi
s'arrête net et le journal applicatif écrit `sms.platform_quota_reached`.
**Démonstration seulement** (`SEUIL_DEMO_MODE=1` et `SEUIL_SMS_ADAPTER=demo_email`, ADR-0028, addendum du 27/11) : chaque
SMS est remis par e-mail (texte exact, objet « SMS (démonstration) — … ») dans la boîte de démonstration, et visible dans
« Envois » (« Voir le SMS »). En plus, un vrai e-mail part par un service de relais de notifications (HTTPS) vers les seules adresses de
`SEUIL_DEMO_SMS_EMAIL_ALLOWLIST` (virgules ; vide = aucun envoi réel), au plus `SEUIL_DEMO_SMS_EMAIL_DAILY_MAX` par jour
(30 par défaut) ; `SEUIL_DEMO_ARC_NOTIFICATIONS_URL` (HTTPS, base `…/api/arc-notifications`) et
`SEUIL_DEMO_ARC_NOTIFICATIONS_TOKEN` dans `.env` seulement. Refusé au démarrage en production sans le mode démonstration.
La copie par e-mail compte dans le quota quotidien d'e-mails visiteurs (`Notifier::DAILY_VISITOR_EMAILS_MAX`) : quota
atteint, ni copie ni relais (ligne « Non remis (quota du jour) »). L'écran Intégrations ne dit « boîte de réception de la
démonstration » que si le SMTP réel vise un hôte de `SEUIL_DEMO_MAILBOX_HOSTS` (virgules, `mailpit` par défaut) ;
sinon la messagerie y reste « Système réel configuré ».
En démonstration seulement, chaque e-mail remis est gardé tel que reçu (objet, texte, noms des pièces jointes), chiffré
sur sa ligne, et se lit dans « Envois » (« Voir l'e-mail », administrateur) : la boîte de démonstration n'est pas exposée.
Jamais l'alerte de la liste de surveillance ; l'export programmé n'est montré qu'à son destinataire. Hors démonstration,
rien n'est gardé.
**Attention à l'indicatif « 1 »** : il ne désigne pas seulement les États-Unis et le Canada, mais aussi une vingtaine de
pays des Caraïbes (Jamaïque, Dominique, Grenade…), parmi les destinations les plus utilisées par la fraude au pompage.
Ne l'ajoutez à `SMS_ALLOWED_COUNTRY_CODES` (ou `sms_country_codes` d'une entité) qu'en connaissance de cause, et
demandez au fournisseur SMS de bloquer ces destinations de son côté.
**Compte d'envoi** (CDC §3.2) : par défaut, toutes les entités envoient par le compte de la plateforme ci-dessus (celui
d'Axionyx en Cloud). Une entité qui a son propre contrat chez le même fournisseur reçoit son compte, son jeton et son
expéditeur, chiffrés en base : `SMS_TENANT_ACCOUNT=AC… SMS_TENANT_TOKEN=… SMS_TENANT_SENDER=+41… bin/dc bin/rails
"seuil:sms:credentials[acme]"` (jeton lu dans l'environnement, jamais affiché ; changement journalisé
`tenant.sms_credentials_changed` sans le jeton) ; `bin/rails "seuil:sms:clear_credentials[acme]"` la ramène au compte
de la plateforme. L'adresse, le délai, le contrat et les plafonds restent ceux de la plateforme. L'écran Intégrations
dit quel compte envoie (« compte de l'entité » ou « compte de la plateforme »). Si le compte de l'entité est refusé
(jeton révoqué), l'alerte d'évacuation repart par le compte de la plateforme (journal `sms.tenant_account_refused`) ;
les autres SMS échouent, à corriger.
Confirmation du contrat : `SMS_CHECK_TO=+41… bin/dc bin/contract-check sms [--confirm]` envoie un SMS de contrôle à ce
numéro, relit son statut de remise et écrit un rapport sans secret dans `tmp/contract-check/`.
### Pré-annonce depuis Outlook (INT-11, VIS-15)

Une boîte **dédiée** (par exemple `visites@acme.example`) reçoit les invitations de réunion que les hôtes y envoient
(ajoutée comme participant ; sans réglage, `none` en production : rien n'est relevé). Arc Seuil la relève toutes les 5 minutes en IMAP (`SEUIL_MAILBOX_ADAPTER=imap`,
`InboundInvitationsJob`) : `SEUIL_INVITATIONS_ADDRESS`, `SEUIL_INVITATIONS_IMAP_HOST`, `_PORT` (993, TLS, certificat
vérifié), `_USER`, `_PASSWORD` (compte de cette seule boîte), `_FOLDER` (INBOX), `_ARCHIVE` (dossier où chaque message
lu est rangé), `SEUIL_INVITATIONS_AUTHSERV_ID` (identifiant que votre serveur de réception inscrit dans l'en-tête
`Authentication-Results`, RFC 8601 : seul cet en-tête, le premier du message, fait foi ; un en-tête écrit par
l'expéditeur est ignoré ; sans ce réglage, toute proposition porte « expéditeur non authentifié ») ; « authentifié » veut dire
`dmarc=pass` pour le domaine exact de l'expéditeur affiché (`header.from`), jamais SPF ou DKIM seuls. Exchange Online
n'inscrit pas d'authserv-id dans cet en-tête : derrière une boîte Microsoft 365 relevée directement, toute proposition
reste « non authentifiée » (l'hôte confirme quand même, en connaissance de cause) ; pour l'obtenir, faites passer le
courrier par un serveur de réception qui inscrit son authserv-id. Aucune route
publique ne reçoit de courrier. L'organisateur doit être l'expéditeur et un collaborateur
connu qui pré-annonce dans une entité ; une adresse `visites+slug@…` désigne l'entité quand il en a plusieurs. Sinon le
message est rangé sans réponse. La réunion devient une **proposition** que l'hôte confirme (Visites → « Invitations
Outlook à confirmer ») ; une modification ou une annulation de la réunion se propose de même. Les fuseaux Windows
d'Outlook sont convertis (zones d'Europe et principales) ; un fuseau inconnu laisse l'heure à saisir.
Avec Microsoft 365 : boîte partagée avec un compte IMAP dédié (authentification moderne selon la politique du tenant) ;
l'accès par Graph reste à ajouter si l'IMAP est fermé (pièce extérieure : boîte de test).

**Exigence d'installation (RFC 8601 §5) — sans elle, la mention « expéditeur authentifié » ne vaut rien.** Le serveur
qui reçoit le courrier de la boîte dédiée DOIT retirer tout en-tête `Authentication-Results` entrant qui porte son propre
authserv-id, puis ajouter le sien EN TÊTE du message. Sinon un expéditeur pourrait écrire lui-même un en-tête à cet
identifiant. Avant la mise en service, cochez :

- [ ] l'identifiant `SEUIL_INVITATIONS_AUTHSERV_ID` est celui que votre serveur inscrit (lisez l'en-tête d'un message
  reçu dans la boîte : c'est le premier mot après `Authentication-Results:`) ;
- [ ] envoi d'essai depuis l'extérieur d'un message portant un faux `Authentication-Results: <votre authserv-id>;
  dmarc=pass header.from=<votre domaine>` : dans la boîte, cet en-tête a disparu, ou se trouve SOUS celui de votre
  serveur, et la proposition apparaît « non authentifiée ». Demandez la garantie écrite à votre hébergeur de messagerie
  (par exemple Infomaniak ou Microsoft 365) s'il ne permet pas l'essai.

Un en-tête `From` à plusieurs adresses n'est jamais authentifié. Une proposition non authentifiée s'affiche avec un
avertissement ; ses invités ne sont jamais repris d'office : l'hôte ajoute lui-même chacun d'eux.


### Impression des étiquettes (REC-07, INT-06)

Défaut `SEUIL_PRINTING_ADAPTER=browser` (Q3) : l'étiquette est un PDF au format du support du site (62 × 100 mm par
défaut, réglable dans Administration → Sites). Le poste d'accueil l'imprime par la boîte d'impression du navigateur ;
l'iPad du kiosque par AirPrint (« Imprimer mon badge »). Choisissez l'imprimante d'étiquettes et le format du support
dans la boîte d'impression, échelle 100 %. Aucun serveur d'impression (IPP/CUPS) n'est pris en charge tant que Q3 ne
l'a pas demandé.

### Copie hors ligne de la liste d'urgence (URG-05, DISP-03)

Pour les rôles Sécurité, Réceptionniste et Administrateur, la page du back-office garde le dernier PDF de la liste
d'urgence de chaque site. Il est chiffré (AES-GCM) avec une clé que la page génère elle-même, non extractible, et
garde dans le navigateur (IndexedDB) ; elle est rattachée au marqueur sans secret du cookie `seuil_offline_id`, que
le serveur pose pour cette session et cette entité et qui expire avec la session (marqueur absent ou différent :
copies et clé effacées). Limite par nature : un script exécuté sur le même site peut utiliser la clé tant qu'elle est
là, jamais la copier. Chaque copie dure 8 h au plus, fin de journée
du site au plus tard. Le service worker (portée `/app`) ne garde qu'une page de repli sans donnée
(`public/app-emergency-offline.html`). Les copies sont effacées à la déconnexion, au refus de la session, au
changement d'entité et pour un rôle sans droit. Les navigateurs n'acceptent un service worker qu'en **HTTPS** (ou
sur `localhost`) : servez le poste d'accueil en HTTPS. La
décision Q-L2-9 (un PDF nominatif en cache sur le poste) est à valider par le délégué à la protection des données de
l'entreprise.

### Messagerie : SMTP ou Microsoft 365 (INT-03)

SMTP (défaut) : `SEUIL_MESSAGING_ADAPTER=smtp` et les réglages SMTP de l'environnement. Microsoft 365 par l'API Graph
(Q-L2-11) : `SEUIL_MESSAGING_ADAPTER=microsoft365`, `M365_TENANT_ID`, `M365_CLIENT_ID`, `M365_CLIENT_SECRET`,
`M365_MAILBOX` (boîte d'envoi, identique à `SEUIL_MAIL_FROM`). Dans Entra : une application avec la permission
d'application `Mail.Send`, limitée à cette seule boîte par une stratégie d'accès d'application (Exchange
`New-ApplicationAccessPolicy`). Un refus définitif du serveur (SMTP 5xx, Graph 4xx) marque l'envoi en échec sans
relance ; une indisponibilité est relancée cinq fois. Au-delà de la limite de 4 Mo d'une requête Graph, le message
part sans ses pièces jointes facultatives (plans, règlements à lire), avec son QR et son invitation `.ics` : gardez
des plans légers (moins de 1 Mo). Les accusés de non-remise asynchrones ne sont pas suivis (Q-L2-12). L'écran « Envois » de l'administrateur montre statut, tentatives et motif, sans contenu.

### Intranet : annonces des visites d'entreprise (INT-05)

Seules les visites cochées « Annoncer sur l'intranet » (case cochée par défaut selon le type) sont publiées, avec un
contenu minimal : titre, date, site, entreprise visiteuse, jamais un nom de personne ni le motif (Q-L2-13).
Le titre est refusé s'il reprend le prénom ou le nom d'un visiteur de la visite ou de l'hôte. Ce contrôle est une
aide, pas une garantie : il compare des mots entiers de 3 lettres au moins, sans accents ni casse, et ne détecte ni
un prénom court (« Léa »), ni un diminutif, ni une faute de frappe, ni le nom d'une personne absente de la visite.
La consigne « aucun nom de personne » reste celle de l'hôte, rappelée au formulaire.
- **Flux** : `GET /api/v1/announcements` (JSON) ou `/api/v1/announcements.rss` (RSS 2.0), avec un jeton d'API de
  l'entité (portée `read`) ; visites des 30 prochains jours.
- **Webhook** : `SEUIL_INTRANET_ADAPTER=webhook`, `SEUIL_INTRANET_WEBHOOK_URL` (HTTPS obligatoire),
  `SEUIL_INTRANET_WEBHOOK_SECRET`, et facultativement `SEUIL_INTRANET_WEBHOOK_ALLOWED_HOSTS`. `POST` à la publication
  et à la modification, `DELETE {url}/{id}` au retrait (annulation). Chaque appel porte `X-Seuil-Timestamp` (secondes
  UNIX) et `X-Seuil-Signature: sha256=<HMAC-SHA256 du secret sur « horodatage.MÉTHODE.chemin?query.corps »>` (corps
  vide pour `DELETE`) ; l'intranet recalcule la
  signature, la compare en temps constant et refuse un horodatage de plus de 5 minutes (rejeu). Aucune redirection
  n'est suivie. La signature porte sur le chemin envoyé par Arc Seuil : un proxy qui le réécrit avant l'intranet
  (préfixe ajouté ou retiré) doit être pris en compte par l'intranet, qui vérifie alors la signature sur le chemin
  d'origine.

### Pass visiteur Apple Wallet et Google Wallet (OPT-03)

Facultatif. Configuré, l'invitation propose « Apple Wallet » et/ou « Google Wallet » : le pass porte le même QR
d'arrivée que l'e-mail, sans nom ni coordonnée du visiteur. Sans configuration, aucun lien n'est proposé.
- **Apple** : `SEUIL_WALLET_APPLE_PASS_TYPE_ID`, `SEUIL_WALLET_APPLE_TEAM_ID`, et les chemins PEM
  `SEUIL_WALLET_APPLE_CERT` (certificat Pass Type ID), `SEUIL_WALLET_APPLE_KEY` (sa clé ;
  `SEUIL_WALLET_APPLE_KEY_PASSWORD` si elle est chiffrée) et `SEUIL_WALLET_APPLE_WWDR` (certificat intermédiaire WWDR
  d'Apple). Il faut un compte développeur Apple.
- **Google** : `SEUIL_WALLET_GOOGLE_ISSUER_ID`, `SEUIL_WALLET_GOOGLE_SERVICE_ACCOUNT` (adresse du compte de service) et
  `SEUIL_WALLET_GOOGLE_KEY` (chemin de sa clé privée PEM), et une classe générique `<issuer>.seuil_visit` créée dans la
  console Google Wallet. Arc Seuil n'appelle pas Google : le navigateur du visiteur ouvre le lien signé.

Les fichiers de clés restent hors du dépôt, lisibles par le seul conteneur. Tant que le compte n'a pas été éprouvé
chez Apple ou Google, le pass est réputé « non vérifié » (code et signatures prouvés contre des certificats de test).

### Compte de secours (sans annuaire)

```bash
bin/dc bin/rails "seuil:rescue_account[admin.secours,Compte de secours]"
```

Mot de passe, URI TOTP et codes de secours sont affichés une seule fois ; attribuez ensuite un rôle au compte.

**Verrouillage (SECU-08).** Après 10 échecs consécutifs (mot de passe ou code TOTP), le compte de secours est verrouillé
jusqu'à son déblocage ; une connexion réussie remet le compteur à zéro. La réponse reste celle d'un mot de passe ou
d'un code faux, et les autres administrateurs de chaque entité où le compte a un rôle reçoivent un e-mail. Un
administrateur le débloque depuis l'écran « Rôles » (jamais son propre compte). Les comptes de l'annuaire et de la
connexion unique ne sont jamais verrouillés par Arc Seuil : leur politique appartient à l'annuaire.

Dernier administrateur verrouillé, sans personne pour le débloquer à l'écran : depuis la console du serveur,

```bash
bin/dc bin/rails "seuil:unlock[admin.secours]"
```

Le déblocage est inscrit au journal d'audit (`rescue_account.unlocked`, acteur « console »). Si les essais ne venaient
pas de vous, changez aussi le mot de passe et le TOTP (`seuil:rescue_account`, ci-dessus).

## Production (Community)

- **Le fichier `.env` de production** : copiez `.env.production.example` (jamais `.env.example`, modèle du
  développement dont les adaptateurs `fake` sont refusés au démarrage) vers `.env` sur le serveur, réservez-le à
  son propriétaire (`chmod 600 .env` : il porte les secrets), puis remplacez chaque `<A_REMPLIR>` : `SEUIL_HOST`,
  la base (`DB_HOST`, mots de passe des deux comptes), les secrets
  (`bin/rails secret` ou `openssl rand -hex 32`, à sauvegarder avec la base), la messagerie (`SMTP_*`,
  `SEUIL_MAIL_FROM`), le jeton de la sonde et la clé publique des sauvegardes. Chaque adaptateur y vaut `none` (non
  relié) ou un connecteur sans système externe (phrase Wi-Fi du jour, impression navigateur, SMTP) ; remplacez `none`
  par le connecteur réel une fois réglé (sections ci-dessus). Aucune ligne `SEUIL_*_ADAPTER=fake` en production :
  l'application refuse de démarrer, avec un message qui nomme le domaine. De même pour les secrets : une variable
  restée à `<A_REMPLIR>` (ou `generate-me`), une clé de chiffrement, `SECRET_KEY_BASE` ou un mot de passe de la base
  vide, égal à sa valeur de `.env.example` ou de moins de 32 caractères refusent le démarrage, chaque variable nommée
  (jamais sa valeur). Les mots de passe des deux comptes MySQL suivent la même règle : 32 caractères au moins, à créer
  ainsi sur le serveur MySQL (`openssl rand -hex 32`). Le mot de passe du compte de migration n'est exigé que par les
  tâches `db:*` (Kamal ne le donne qu'au rôle `migrate`).
- **Première installation, sans données de démonstration** : `bin/rails db:prepare`, puis
  `SEUIL_INSTALL_TENANT_NAME="Votre entité SA" bin/rails "seuil:install[votre-entite,admin.local,Nom de l'administrateur]"`.
  La tâche crée les rôles intégrés, la première entité et un administrateur LOCAL avec TOTP (mot de passe, lien
  d'authentification et codes de secours affichés une seule fois : à conserver hors ligne). **Session interactive
  seulement** : jamais dans une CI, un cron ou un journal de déploiement ; hors d'un terminal, elle refuse, sauf si
  `SEUIL_INSTALL_SECRETS_FILE=/chemin/neuf` est réglé (fichier créé en 0600, à supprimer après lecture). Elle est
  refusée en mode démonstration et dès qu'une entité existe. `FORCE=1` attribue seulement le rôle administrateur à un
  compte EXISTANT et actif d'une entité EXISTANTE, sans rien modifier d'autre (un compte de l'annuaire reste un compte
  de l'annuaire, un compte désactivé n'est jamais rouvert, un slug inconnu est refusé). En production, `db:prepare`
  n'installe jamais les données de démonstration (sauf `SEUIL_DEMO_MODE=1`).
  Raccordez ensuite l'annuaire (rôles par groupes) depuis cet administrateur.
- **À chaque mise à jour** : `bin/rails db:migrate` (ou `db:prepare`) enchaîne `seuil:roles:sync` : les permissions
  ajoutées par une nouvelle version rejoignent les rôles intégrés (jamais de retrait, rôles des entités intacts,
  journal `roles.synced`). L'alias `migrate` de Kamal et `bin/restore` en profitent donc ; sans migration, lancez
  `bin/rails seuil:roles:sync`, sinon une permission nouvelle (par exemple « Approuver les visites ») n'atteint
  personne.
- Derrière votre reverse proxy TLS (HSTS activé par Rails ; `SEUIL_ASSUME_SSL=true`), **TLS 1.2 minimum** (SECU-02) :
  sous Nginx `ssl_protocols TLSv1.2 TLSv1.3;`, sous Caddy c'est le réglage par défaut ; HTTP en clair seulement pour la
  redirection vers HTTPS.
- `SEUIL_HOST=seuil.exemple.ch` (obligatoire, nom d'hôte nu sans `https://` ni port : l'application refuse de démarrer
  sans, ou avec un schéma ou un port) et, si besoin,
  `SEUIL_EXTRA_HOSTS=accueil.exemple.ch` : seuls ces hôtes sont servis (protection contre un en-tête `Host` forgé ;
  la politique de sécurité du WebSocket temps réel en dépend). `GET /up` répond quel que soit l'hôte.
- MySQL externe : créez deux comptes comme `docker/mysql/init.sh` (`GRANT SELECT, INSERT, UPDATE, DELETE ON seuil_%.*`
  au compte applicatif ; `GRANT ALL` au compte de migration). Le compte applicatif ne doit jamais pouvoir
  `TRUNCATE`/`DROP`/`ALTER` (journal d'audit). Par l'assistant (`compose.community.yaml`) : `SEUIL_EXTERNAL_DATABASE=1` et
  `COMPOSE_FILE=compose.community.yaml:compose.base-externe.yaml` dans le `.env` à côté du fichier compose, avant le
  premier démarrage, puis des commandes sans `-f` : aucun MySQL local n'est créé ni démarré
  ([Base externe : pas de MySQL local](installation-assistant.md#ce-que-lance-composecommunityyaml)).
- MySQL : si vous utilisez votre propre serveur avec journal binaire, accordez `SUPER` à l'utilisateur de migration
  ou activez `log_bin_trust_function_creators=1` (triggers du journal d'audit). L'assistant le contrôle à « Tester la connexion »
  (journal binaire actif par défaut sur MySQL 8.4).
- Noms dans toute écriture sur les PDF (liste d'urgence, copie hors ligne, rapport post-évacuation, étiquettes) :
  DejaVu Sans est embarquée (latin étendu, grec, cyrillique, hébreu, arabe) ; les idéogrammes (chinois, japonais,
  coréen) viennent de `fonts-wqy-microhei`, installée par l'étage de base du Dockerfile. Une image de production
  construite autrement doit l'installer aussi (ou `SEUIL_PDF_CJK_FONT=/chemin/police.ttc`) : sans elle, un idéogramme
  s'imprime « ? » et le PDF le signale en tête. L'arabe et l'hébreu s'impriment liés et de droite à gauche grâce à ICU
  (paquet `libicu72`, installé dans l'étage de base et dans l'image de production). Sans lui, les PDF restent servis,
  l'arabe en lettres isolées de gauche à droite, et le journal de l'application le dit (`PdfFonts : ordre de droite à
  gauche indisponible (LoadError, …)`).
- Plafonnez la taille des requêtes au proxy (ex. `client_max_body_size 51m;` sous Nginx) : l'application refuse déjà
  au-delà de 6 Mo (`Seuil::BodyLimit`, 413) avant de lire le corps, sauf deux routes à plafond propre : la vidéo des
  consignes de sécurité (31 Mo) et le questionnaire de pré-visite (51 Mo, borné en débit). Un proxy à 6 Mo refuserait
  ces deux envois. Ce plafond du proxy est **obligatoire** : celui de l'application lit `Content-Length`, qu'un envoi en
  `Transfer-Encoding: chunked` ne porte pas ; seul le proxy borne alors le corps (voir docs/securite/test-intrusion.md).
- Sauvegarde quotidienne chiffrée (`bin/backup` : MySQL, `storage/`, `.env`), restauration (`bin/restore`) et
  contrôle trimestriel (`bin/restore-check`) : voir le [guide d'exploitation](exploitation.md).
- Journaux : JSON sur la sortie standard. Sondes : `GET /up` (public) et `GET /up/jobs` (files de tâches, jeton
  `SEUIL_OPS_TOKEN`), voir le [guide d'exploitation](exploitation.md).

## Tablettes du kiosque

- **iPadOS 17.2 ou plus récent** (Safari 17.2) : les navigateurs plus anciens sont refusés par `allow_browser
  :modern` (réponse 426 « navigateur non supporté »). Vérifier la version de chaque iPad avant le déploiement.
- Le kiosque s'installe comme application (Safari → Partager → « Sur l'écran d'accueil ») et se verrouille par
  l'Accès guidé. La caméra (QR) et le service worker (page de repli hors ligne) exigent HTTPS.
- Aucune donnée de visiteur ne reste sur la tablette : réponses du kiosque en `Cache-Control: no-store`, saisie
  effacée après 60 s d'inactivité, cache du service worker limité aux fichiers statiques.
- Le zoom par pincement est permis au kiosque (WCAG 2.1 AA, critère 1.4.4 ; CDC §7.5) ; le double-tap ne zoome pas
  sur les boutons. Une page web ne peut pas remettre le zoom à 100 % : si un visiteur laisse l'écran agrandi, la
  réception le ramène d'un pincement. À vérifier lors de la démonstration sur iPad réel, Accès guidé actif.

### Recette sur iPad réel en réseau local (profil `tls`, ADR-0022 proposée)

Sur un poste de développement, la caméra et le service worker refusent `http://192.168.x.y:3400`. Le profil `tls`
ajoute Caddy (HTTPS avec sa propre autorité locale) devant une instance Rails qui sert les ressources Vite
construites, comme en production.

Ports : tous les services du `compose.yaml` publient leurs ports sur la **boucle locale** (`SEUIL_BIND_ADDRESS`,
défaut `127.0.0.1`), jamais sur toutes les adresses : sans adresse, Docker écoute sur `0.0.0.0` et `[::]`, souvent
avant les règles du pare-feu. Caddy a sa propre adresse (`SEUIL_TLS_BIND_ADDRESS`), la boucle locale par défaut
elle aussi : pour l'iPad, donner l'adresse de la carte du réseau de recette au lancement, jamais `0.0.0.0` (toute
l'application sur tous les réseaux de l'hôte). Ne pas fixer `SEUIL_BIND_ADDRESS` dans `.env` sauf besoin explicite et
temporaire. `spec/bin/compose_ports_spec.rb` (dans `bin/ci`) refuse tout port sans adresse. Une pile déjà démarrée
prend le nouveau `compose.yaml` en recréant le service concerné (`docker compose up -d openldap`), sans `down -v`.

1. Démarrer, avec l'adresse IP du poste sur le Wi-Fi de l'iPad (ou un nom résolu par le réseau local) :
   `SEUIL_TLS_HOST=192.168.1.20 SEUIL_TLS_BIND_ADDRESS=192.168.1.20 docker compose --profile tls up -d recette-web caddy` (port `3443` ;
   `SEUIL_TLS_PORT` pour en changer). La première construction des ressources prend une minute.
2. Récupérer le certificat racine de l'autorité locale :
   `docker compose cp caddy:/data/caddy/pki/authorities/local/root.crt tmp/seuil-recette-ca.crt`, puis le
   transmettre à l'iPad (AirDrop ou e-mail).
3. Sur l'iPad : Réglages → Profil téléchargé → Installer ; puis Réglages → Général → Informations → Réglages des
   certificats → activer la confiance totale pour « Caddy Local Authority ».
4. Ouvrir `https://192.168.1.20:3443/kiosk` dans Safari, activer la tablette avec un code émis depuis
   l'accueil du back-office par un administrateur (`/app`, « Kiosques », « Enregistrer la tablette » puis « Générer un
   code » sur sa ligne), l'ajouter à l'écran d'accueil,
   puis verrouiller par l'Accès guidé.
5. Arrêter : `docker compose --profile tls stop recette-web caddy`.

Ce profil sert à la recette seulement : l'autorité de Caddy n'est approuvée que par les appareils où son certificat
a été installé. En production, utilisez votre reverse proxy et un certificat de votre PKI ou public.
