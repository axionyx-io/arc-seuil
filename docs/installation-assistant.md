# Installation par l'assistant web (Arc Seuil Community)

Installation sur un serveur neuf, sans Ruby ni commande Rails à taper : Docker et Docker Compose v2 suffisent.

## En bref

```bash
git clone <dépôt> arc-seuil && cd arc-seuil
docker compose -f compose.community.yaml up -d
docker compose -f compose.community.yaml logs installer
```

`up -d` est la seule commande à taper (image, secrets, base, assistant) ; `logs installer` affiche le jeton
d'installation. `up -d` rend la main tout de suite (la construction de l'image prend quelques minutes la première
fois).
Ouvrez ensuite **http://localhost:8080/install** sur le serveur (ou par un tunnel SSH :
`ssh -L 8080:localhost:8080 serveur`), collez le jeton, suivez les écrans. Une fois l'installation terminée,
Arc Seuil démarre seul, sans autre commande, à la même adresse (port 8080), derrière votre reverse proxy TLS.

**Port.** `8080`, publié sur la boucle locale `127.0.0.1` par défaut (le reverse proxy TLS du même hôte s'y
branche). Pour un autre port ou une autre adresse d'écoute : `SEUIL_HTTP_PORT=9090` et `SEUIL_BIND_ADDRESS=0.0.0.0`
dans l'environnement de la commande (ou un fichier `.env` à côté de `compose.community.yaml`). N'ouvrez jamais
l'assistant sur un réseau public : le jeton le protège, mais il est fait pour une machine que vous tenez.

## Ce que lance `compose.community.yaml`

| Service | Rôle |
|---|---|
| `config` | Tourne quelques secondes à chaque démarrage. S'ils n'existent pas, crée `/config/seuil.env` (volume `seuil_config`) et `/migration/migration.env` (volume `seuil_migration`), droits 0600, avec tous les secrets générés aléatoirement ; s'ils existent, n'y touche jamais. N'affiche aucun secret. |
| `mysql` | MySQL 8.4 (MySQL fourni). Lit ses mots de passe dans les deux fichiers ; à la création de son volume (`seuil_mysql`), crée les deux comptes : `seuil` (lecture et écriture des données seulement) et `seuil_admin` (création des tables, migrations). Avec une base externe et `SEUIL_EXTERNAL_DATABASE=1`, ni créé ni démarré (voir ci-dessous). |
| `installer` | L'assistant, sur le réseau interne (jamais publié : on l'atteint par le port de `web`). S'arrête une fois l'installation finie ; s'arrête aussitôt, sans rien faire, si elle l'est déjà. |
| `migrate` | Attend la fin de l'installation, applique le schéma et les migrations (`db:prepare`, compte de migration) puis s'arrête. Rejoué à chaque démarrage : c'est lui qui fait les mises à jour. |
| `web` | Tient le port 8080. Tant que le schéma n'est pas à jour, relaie `/install` et `/install/*` vers l'assistant. Avant l'installation, tout autre chemin renvoie vers `/install` ; une fois l'installation finie, ou si l'assistant ne répond pas, tout autre chemin reçoit la page « Arc Seuil démarre… ». `/up` répond 200 « installation en cours » (conteneur sain). Ensuite : Arc Seuil seul, `/up` est celui de l'application. |
| `jobs` | Attend le même schéma à jour, puis exécute les tâches de fond (e-mails, purges, statistiques). |

**Moindre privilège (ADR-0006).** `web` et `jobs` ne montent que `seuil_config`, en lecture seule : ils ne tiennent
jamais le mot de passe du compte de migration ni celui de root MySQL, qui vivent dans `seuil_migration`, monté
seulement par `config`, `mysql`, `installer` et `migrate`.

Volumes à sauvegarder : `seuil_config` (clés : sans elles les données chiffrées sont illisibles), `seuil_migration`
(comptes MySQL), `seuil_mysql` (base), `seuil_storage` (fichiers chiffrés) ; `bin/community-backup` les prend tous.

**Base externe : pas de MySQL local.** Si vous choisirez « Base externe » à l'écran 2, posez AVANT le premier
démarrage, à côté de `compose.community.yaml`, le fichier `compose.base-externe.yaml` (fourni avec lui) et un fichier
`.env` :

```bash
SEUIL_EXTERNAL_DATABASE=1
COMPOSE_FILE=compose.community.yaml:compose.base-externe.yaml
```

puis lancez toutes les commandes **sans `-f`**, dans ce dossier :

```bash
docker compose up -d
docker compose logs installer
```

La surcouche donne au service `mysql` un profil jamais activé : il n'est ni créé ni démarré, et aucun volume
`seuil_mysql` n'existe (Compose 2.17 à 2.33 mesurés). Une commande lancée avec `-f compose.community.yaml` seul (celles
de ce guide pour le MySQL fourni, ou des messages de l'assistant) ignore `COMPOSE_FILE` et démarre un MySQL local
**inutile** : Arc Seuil reste sur votre base, rien n'est perdu, et `docker compose rm -sf mysql` l'arrête.
`bin/community-backup` et `bin/community-restore` ajoutent la surcouche d'eux-mêmes quand `SEUIL_EXTERNAL_DATABASE=1`,
et signalent un MySQL local qui tournerait pour rien.

Seule la valeur `1` est admise : toute autre valeur non vide (`0`, `true`, `non`…) arrête la pile au démarrage
(« [config] SEUIL_EXTERNAL_DATABASE=… refusée ») et les deux scripts la refusent avant toute action. Sans aucun réglage
(pas de fichier `.env`), c'est le MySQL fourni, sur toute version de Compose v2. Installation déjà faite avec un MySQL
local qui tourne pour rien : écrivez le `.env` ci-dessus, puis `docker compose rm -sf mysql` (le volume `seuil_mysql`,
inutilisé, peut être supprimé ensuite). Les deux scripts passent alors par un conteneur `migrate` éphémère (client MySQL
de l'image, même configuration et même autorité de certificat que l'application).

## Variables

Générées par le service `config` (jamais demandées, jamais affichées), dans `/config/seuil.env` :
`SECRET_KEY_BASE`, `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`,
`ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT`, `SEUIL_FILE_ENCRYPTION_KEY`, `SEUIL_OPS_TOKEN`,
`SEUIL_DATABASE_PASSWORD`, avec les valeurs par défaut `SEUIL_DATABASE_USER=seuil`, `SEUIL_DATABASE_ADMIN_USER=seuil_admin`,
`DB_HOST=mysql`, `DB_PORT=3306`, `SEUIL_DATABASE_NAME=seuil_production` ; et dans `/migration/migration.env` :
`MYSQL_ROOT_PASSWORD`, `SEUIL_DATABASE_ADMIN_PASSWORD`.

Écrites par l'assistant dans `/config/seuil.env` : `DB_HOST`, `DB_PORT`, `SEUIL_DATABASE_NAME`, `SEUIL_DATABASE_USER`,
`SEUIL_DATABASE_PASSWORD`, `SEUIL_DATABASE_ADMIN_USER` (pour un serveur MySQL existant ; le mot de passe du compte
de migration va dans `/migration/migration.env`) ; `SEUIL_HOST`, `SEUIL_APP_URL`, `SEUIL_ASSUME_SSL`, `SEUIL_FORCE_SSL` (adresse publique) ;
`SEUIL_MESSAGING_ADAPTER` (`smtp` ou `none`), `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD`,
`SMTP_STARTTLS`, `SEUIL_MAIL_FROM` ; et les adaptateurs non reliés de `.env.production.example`
(`SEUIL_DIRECTORY_ADAPTER=none`, `SEUIL_ACCESS_CONTROL_ADAPTER=none`, `SEUIL_WIFI_ADAPTER=daily_passphrase`,
`SEUIL_PRINTING_ADAPTER=browser`, `SEUIL_SMS_ADAPTER=none`, `SEUIL_INTRANET_ADAPTER=none`, `SEUIL_TEAMS_ADAPTER=none`,
`SEUIL_MAILBOX_ADAPTER=none`, `SEUIL_STORAGE_SERVICE=local`).

Pour régler plus tard un connecteur (annuaire, Exos, SMS…), utilisez `bin/seuil-config` par le service `config`, le
seul à monter `/config` en écriture (`web` et `jobs` le montent en lecture seule), puis redémarrez `web` et `jobs` :

```bash
docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set CLE=valeur [CLE=valeur…]
docker compose -f compose.community.yaml restart web jobs
```

Par exemple `… bin/seuil-config set SEUIL_DIRECTORY_ADAPTER=ldap LDAP_HOST=ldap.exemple.ch`. Un **secret** (mot de
passe, jeton, clé d'API, ou URL de webhook ou de flux qui porte sa signature : `SMTP_PASSWORD`, `LDAP_BIND_PASSWORD`,
`TEAMS_WORKFLOW_URL`, `SEUIL_INTRANET_WEBHOOK_URL`…) se donne TOUJOURS par l'entrée standard, jamais en
argument (il finirait dans l'historique du shell et dans la liste des processus ; `bin/seuil-config` le refuse).
Tapé à la main, sans `-T` : la valeur est demandée, saisie masquée (rien ne s'affiche, rien n'est écrit sur le disque
hors de `seuil.env`) :

```bash
docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set LDAP_BIND_PASSWORD
```

Depuis un script, avec `-T`, la valeur arrive par un tube ou un fichier (un fichier garde le secret en clair sur le
disque : effacez-le ensuite) :

```bash
docker compose -f compose.community.yaml run --rm --no-deps -T config bin/seuil-config set LDAP_BIND_PASSWORD < fichier
```

Une clé inconnue n'est jamais répétée dans un message d'erreur (`bin/seuil-config list` donne les clés présentes) ; une valeur vide est refusée pour un secret (pour le retirer : `unset`). `unset CLE [CLE…]` retire des clés ; `list` donne les clés
présentes, valeurs masquées. L'écriture est atomique (fichier temporaire puis renommage, droits 0600). Seules les clés
connues sont acceptées (celles de `.env.production.example` et des connecteurs de `docs/installation.md`) ; les
secrets générés, les comptes MySQL et le compte de migration sont refusés. Le mot de passe du relais SMTP n'a pas de
longueur imposée (il est choisi par le fournisseur) ; une valeur d'exemple (`<A_REMPLIR>`) est refusée au démarrage.

Le fichier `.env.production.example` reste le modèle de l'installation MANUELLE (Kamal, image propre) ; il n'est pas
utilisé par l'assistant.

## Les écrans, dans l'ordre

1. **Jeton d'installation** — langue (français, Deutsch, English) et jeton. Le jeton est affiché dans les journaux
   du service `installer` (`docker compose -f compose.community.yaml logs installer`), dans un encadré
   « JETON D'INSTALLATION ».
   Il change à chaque redémarrage de l'assistant. 10 jetons faux bloquent la saisie du jeton 15 minutes, pour tous ;
   une session déjà ouverte par un jeton valide continue son installation (le blocage est global : quiconque atteint
   l'assistant peut le déclencher ; c'est pourquoi le port reste sur la boucle locale). Pour un nouveau jeton sans
   attendre, tant que l'installation n'est pas lancée (jamais après « Installer ») :
   `docker compose -f compose.community.yaml restart installer`. Aucune session n'est ouverte avant un jeton valide ;
   20 sessions authentifiées au plus, jamais évincées ; une session inactive 30 minutes expire (retour au jeton) et
   libère sa place, sauf celle qui a lancé l'installation.
2. **Base de données** — deux choix :
   - « MySQL fourni (recommandé) » : rien à saisir (hôte `mysql`, comptes déjà créés, mots de passe jamais affichés) ;
     seul le nom de la base est modifiable (doit commencer par `seuil_`, minuscules, chiffres, `_`).
   - « Serveur MySQL existant » : hôte, port (1-65535), nom de la base, compte applicatif et son mot de passe, compte de
     migration et son mot de passe. Créez d'abord ces comptes comme `docker/mysql/init.sh`. Le mot de passe de chacun
     des deux comptes doit tenir sur une ligne, avoir de 32 à 200 caractères et 256 octets au plus (limite de MySQL, en
     UTF-8) et ne pas être une valeur d'exemple publiée (celle de `.env.example`, `<A_REMPLIR>` ou `generate-me`) :
     sinon l'écran refuse avant tout test de connexion, sous le champ en cause : « Sur une ligne, 200 caractères et 256
     octets (UTF-8) au plus : les caractères accentués et les emoji occupent plusieurs octets. », « 32 caractères au
     moins (exigé par Arc Seuil) : changez le mot de passe de ce compte MySQL. » ou « Valeur d'exemple publiée, refusée
     par Arc Seuil : changez le mot de passe de ce compte MySQL. » Pour en générer un : `openssl rand -hex 32` (64
     caractères). En mode externe, le service `mysql` du compose ne sert pas de base à Arc Seuil (`web`, `jobs` et
     `migrate` se connectent à l'hôte saisi) ; il sert seulement de client à `bin/community-backup` et
     `bin/community-restore`. Sa propre base locale est créée au premier `up -d` avec des mots de passe générés ; elle
     ne suit pas les comptes saisis ici (seule une recréation de son volume, par exemple à une restauration, reprend les
     mots de passe de la configuration).

   Serveur existant seulement, **Chiffrement de la connexion** : « Exiger (par défaut) », « Vérifier le certificat » ou
   « Désactivé (réseau de confiance seulement) ». « Exiger » chiffre la connexion sans vérifier l'identité du serveur
   (un intermédiaire actif reste possible ; seul « Vérifier le certificat » l'empêche). « Vérifier le certificat »
   compare l'hôte saisi aux noms du certificat : un nom absent du certificat, ou une adresse IP sans entrée IP, échoue ;
   l'autorité est le fichier fourni par `SEUIL_DB_CA_FILE` s'il n'est pas vide, sinon les certificats du système, et le
   résultat du test dit laquelle (« Autorité : fichier fourni (SEUIL_DB_CA_FILE). » ou « Autorité : certificats du
   système. »). « Désactivé » parle en clair : pour une base sans TLS sur un réseau de confiance seulement. Le MySQL
   fourni n'a pas ce choix (réseau interne de compose).

   Fournir l'autorité : écrivez `SEUIL_DB_CA_FILE=/chemin/sur/le/serveur/ca.pem` dans le fichier `.env` à côté de
   `compose.community.yaml`, fichier lisible (`chmod 644`). Le chemin est absolu, ou commence par `./` : un nom nu
   (`ca.pem`) est lu par compose comme un volume nommé, et le démarrage échoue (« undefined volume »).
   `compose.community.yaml` le monte en lecture seule dans `installer`, `migrate`, `web` et `jobs`
   (`${SEUIL_DB_CA_FILE:-/dev/null}:/run/seuil/db-ca.pem:ro`) ; sans cette variable, rien n'est fourni. Un chemin faux
   ou un fichier illisible n'est jamais ignoré par « Vérifier le certificat » : « Le fichier désigné par
   SEUIL_DB_CA_FILE n'est pas lisible dans les conteneurs : vérifiez son chemin et ses droits (chmod 644), puis relancez
   docker compose -f compose.community.yaml up -d. L'assistant redémarre alors avec un nouveau jeton (docker compose -f
   compose.community.yaml logs installer). » Modifier ce `.env` puis `up -d` recrée l'assistant : nouveau jeton,
   formulaire à ressaisir (seule la configuration déjà écrite reste) ; à faire avant « Installer ».

   Changer plus tard (une base qui passe en TLS) :
   `docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set DB_SSL_MODE=required` (ou
   `verify_identity`, et avec le fichier fourni `DB_SSL_CA=/run/seuil/db-ca.pem`), puis
   `docker compose -f compose.community.yaml up -d` (ou `restart web jobs`). `bin/seuil-config` refuse une valeur vide,
   un mode autre que `required` ou `verify_identity`, et pour `DB_SSL_CA` tout autre chemin que `/run/seuil/db-ca.pem` ;
   `unset DB_SSL_MODE` retire la clé (la connexion repasse alors en clair). Avec `DB_SSL_MODE=verify_identity` et
   `DB_SSL_CA=/run/seuil/db-ca.pem`, sans fichier monté (`SEUIL_DB_CA_FILE` absent), la connexion à la base échoue,
   jamais de repli en clair : Arc Seuil ne démarre pas (la sonde `/up` ne répond pas 200) et les journaux
   (`docker compose -f compose.community.yaml logs migrate web jobs`) disent « TLS/SSL error: no certificate or crl
   found ». Montez le fichier ou retirez `DB_SSL_CA` (la vérification se fait alors avec les certificats du système :
   suffisant seulement si l'autorité du serveur est publique).

   Bouton **Tester la connexion** (obligatoire avant de continuer), contrôles : serveur joignable (délai 5 s) ;
   les deux comptes s'authentifient ; MySQL 8.0 ou plus récent ; le compte applicatif n'a ni `DROP`, ni `ALTER`, ni
   `TRIGGER`, ni `ALL PRIVILEGES` (sinon refus : le journal d'audit en ajout seul en dépend) ; journal binaire du
   serveur : MySQL 8.4 l'active par défaut, et le compte de migration ne peut alors créer les triggers du journal d'audit
   (erreur 1419) que si `log_bin_trust_function_creators=1` (`SET PERSIST log_bin_trust_function_creators=1`, par un
   administrateur du serveur) ou s'il a `SUPER` : sinon refus « Le journal binaire de ce serveur MySQL est actif… »,
   avant toute installation ; base absente ou vide (sinon refus, voir « Échec et relance »). Messages possibles : « serveur injoignable », « identifiants refusés »,
   « version de MySQL trop ancienne », « le compte applicatif a des droits de structure », « base déjà utilisée » ; avec
   le chiffrement : « Connexion chiffrée impossible : le serveur refuse TLS, ou son certificat n'est pas reconnu par
   l'autorité choisie. » ; avec « Désactivé » contre un serveur qui exige TLS : « Le serveur exige une connexion
   chiffrée : choisissez « Exiger » ou « Vérifier le certificat ». » Quand la cause d'un serveur injoignable est
   connue, une phrase fixe la précise (par numéro d'erreur, jamais le texte du serveur) : hôte inconnu, connexion
   refusée (aucun MySQL n'écoute sur ce port, ou un pare-feu refuse), hôte injoignable (aucune route, ou pare-feu qui
   rejette), serveur qui ne répond pas (délai dépassé), base de données inconnue ; sinon, le message générique
   seul. La même cause suit « toujours pas prêt après 30 secondes » et l'échec de l'étape « Bases de données » à la
   page de suivi.
3. **Adresse publique** — l'adresse à laquelle les utilisateurs ouvriront Arc Seuil, par exemple
   `https://accueil.exemple.ch` (sans chemin ni port pour `https`). Une adresse `http://` est acceptée pour un essai,
   avec un avertissement : cookies non sécurisés, aucun HSTS.
   En production, toujours une adresse `https://` ; `http://` seulement pour un essai en réseau local.
4. **Première entité et administrateur** — nom de l'entité (ex. « Acme SA »), identifiant de l'entité (minuscules,
   chiffres, tirets : `acme`), identifiant de l'administrateur (ex. `admin.local`) et son nom. Le compte est un
   compte de secours LOCAL avec double authentification (TOTP) : son mot de passe est généré, jamais choisi.
5. **Messagerie (facultative)** — serveur SMTP, port (587 par défaut), compte, mot de passe, STARTTLS (oui par
   défaut), adresse d'expédition. « Passer » : la messagerie reste non reliée (`none`) ; aucun e-mail n'est envoyé,
   chaque envoi est tracé comme refusé ; réglable plus tard.
6. **Récapitulatif et installation** — résumé (aucun mot de passe affiché), bouton **Installer**. Une page de suivi
   se met à jour seule : création des bases (4 : données, cache, files, temps réel), schéma et migrations par le compte
   de migration, rôles intégrés, entité, administrateur. Une à deux minutes.
7. **Installation terminée** — la dernière page de l'assistant. Elle affiche d'abord « Elles ne s'affichent qu'une
   fois : préparez de quoi les noter. » et le bouton **Afficher les informations de l'administrateur** ; l'ouvrir (lien
   de la page d'attente, aperçu de lien) n'affiche ni ne consomme rien. Au clic seulement, une seule fois, elle montre
   l'identifiant, le **mot de passe**, le **QR code TOTP** (à scanner dans une application d'authentification) et les
   **codes de secours** de l'administrateur : « Notez ces informations maintenant : elles ne sont affichées qu'une seule
   fois. Ne rechargez pas cette page : Arc Seuil prend le relais en quelques secondes, et un rechargement pourrait ne
   plus les montrer. » Un second envoi du même bouton dans les 30 secondes (double clic, ou rechargement qui renvoie le
   formulaire) remontre la même page, tant que l'assistant n'a pas passé la main à Arc Seuil ; au-delà, depuis un autre
   onglet ou après un nouvel affichage de la page, elles ne sont plus montrées : « Les informations de l'administrateur
   ont déjà été affichées, dans un autre onglet ou plus tôt dans celui-ci. » ; si la page ne s'est pas affichée en
   entier (connexion coupée), les codes sont perdus de même. Sans affichage de cette page, l'assistant se ferme 15
   minutes après la fin de l'installation et Arc Seuil s'ouvre ; des codes non affichés sont perdus. Si l'assistant a
   redémarré avant leur affichage, ils sont perdus de même et Arc Seuil s'ouvre sans attendre ces 15 minutes (voir « Arc
   Seuil reste sur « Arc Seuil démarre… » », ci-dessous). Perdus, ou oubliés plus tard, aucun écran d'Arc Seuil ne les
   régénère ; sur le serveur, dans le dossier d'installation, cette commande refait le mot de passe, le TOTP et les
   codes de secours de ce compte (son rôle d'administrateur est gardé ; la page des codes la donne remplie) :
   `docker compose -f compose.community.yaml exec web bin/rails "seuil:rescue_account[<identifiant>,<nom>]"`. Rappel :
   sauvegardez (`bin/community-backup`). La page donne ensuite l'adresse, `<adresse de l'étape 3>/app`, prête dans une
   minute environ (le temps d'appliquer le schéma) : « Ouvrez exactement cette adresse, celle saisie à l'étape 3. »
   Toute autre adresse est refusée, même `127.0.0.1`, `localhost` ou l'adresse IP du serveur (page « Blocked hosts »).
   Après la case « J'ai noté le mot de passe, le TOTP et les codes de secours », le bouton **Ouvrir Arc Seuil** mène
   directement à cette adresse : « Après le clic, la page « Arc Seuil démarre… » s'affiche et se recharge seule. » Puis
   la page de connexion. Aucune autre commande.

## Verrouillage

- La fin réussie écrit `/config/installed`. Dès lors, l'assistant ne se lance plus jamais (`installer` s'arrête
  aussitôt), et `/install` comme `/install/*` répondent 410 par Arc Seuil : « Les informations de l'administrateur ont
  déjà été affichées » (FR, DE, EN), un lien vers la connexion, aucune donnée ; un onglet de l'assistant resté ouvert et
  cliqué après la remise reçoit donc cette phrase, jamais un 404 (sans `/config/installed`, 404).
- Même sans ce fichier (volume `seuil_config` perdu ou recréé), l'assistant refuse toute installation sur une base
  qui contient déjà des tables : il ne lance jamais la création du schéma par-dessus des données.
- Une seule installation à la fois (verrou de fichier), et la création de l'administrateur refuse dès qu'une entité
  existe en base.

## Sécurité de l'assistant

- **Adresse d'écoute** : laissez `SEUIL_BIND_ADDRESS` à `127.0.0.1` (valeur par défaut) sauf besoin, et passez par le
  reverse proxy TLS du même hôte ou par un tunnel SSH ; le port de l'assistant ne doit pas être joignable depuis un
  réseau public.
- **Durée de vie** : l'assistant tourne de son démarrage jusqu'à la fin de l'installation, puis au plus 15 minutes, le
  temps d'afficher les codes de l'administrateur ; ensuite il s'arrête et ne sert plus : relancé par `up -d`, il sort
  aussitôt (« installation déjà faite : rien à faire »), sans servir ni afficher de jeton (`/config/installed`).
- **En-têtes** : l'assistant et la page « Arc Seuil démarre… » de la porte (503) envoient `Permissions-Policy`, qui
  refuse à toute origine, même la leur, les 17 fonctions du navigateur qu'elle nomme : `accelerometer`, `bluetooth`,
  `camera`, `display-capture`, `fullscreen`, `geolocation`, `gyroscope`, `hid`, `magnetometer`, `microphone`, `midi`,
  `payment`, `publickey-credentials-get`, `screen-wake-lock`, `serial`, `usb`, `xr-spatial-tracking`. L'assistant ne
  pose pas HSTS : il tourne souvent en HTTP sur la boucle locale ou derrière votre reverse proxy, qui seul décide de
  HSTS pour le nom ; TLS et HSTS sont ceux de votre reverse proxy.
- **Page « Arc Seuil démarre… » : deux serveurs.** Pendant l'installation et les migrations, c'est la porte (503, nos
  fichiers) : `Permissions-Policy` ci-dessus, `Cache-Control: no-store`, `X-Frame-Options: DENY` et
  `frame-ancestors 'none'`. Dans les seules secondes où rien n'écoute encore derrière Thruster (démarrage du conteneur
  `web`, puis passage de la porte à Arc Seuil), c'est Thruster qui répond 502 avec la même page : son corps vient de nos
  fichiers, ses en-têtes de Thruster, qui n'en ajoute aucun (mesuré, Thruster 0.1.27 : `Content-Type`, `Vary`,
  `X-Cache`, `X-Request-Id`, `Date`, `Content-Length`) et n'offre aucun réglage pour en poser. Ce que cela laisse :
  une réponse 502 n'est jamais mise en cache sans en-tête qui le demande (RFC 9111, § 4.2.2 : 502 n'est pas « cacheable
  par heuristique ») ; la page ne contient rien à cliquer ni à exécuter (ni lien, ni formulaire, ni script, ni style :
  un cadre n'y a aucune prise) et se recharge seule vers `/`, qui reçoit les en-têtes d'Arc Seuil ou de la porte. Votre
  reverse proxy peut ajouter ces en-têtes à toute réponse s'il le faut (`spec/lib/seuil/installer/starting_page_502_spec.rb`
  garde ces faits : version de Thruster, page sans élément actif).
- **Jeton** : il s'affiche dans le journal du conteneur `installer`
  (`docker compose -f compose.community.yaml logs installer`) ; qui lit les journaux Docker du serveur peut l'obtenir,
  mais un tel accès vaut déjà presque celui de root. Il change à chaque redémarrage de l'assistant. Une requête sans
  jeton valide ne déclenche aucune connexion à MySQL.
- **Test de connexion** : le détenteur du jeton peut faire tester par « Tester la connexion » (écran 2) n'importe quelle
  adresse TCP joignable depuis l'assistant (hôte et port libres : nom, adresse IP, réseau de compose, passerelle vers
  l'hôte) ; l'écran ne rend qu'un message par classe (injoignable, identifiants refusés, version, droits, base non vide,
  chiffrement ; pour un serveur injoignable, la cause connue : hôte inconnu, connexion refusée, hôte injoignable, délai
  dépassé, base
  inconnue ; quand le client MySQL ne dit pas la cause, une seconde connexion TCP courte vers le même hôte et le même
  port la lit, au même délai), jamais la réponse du serveur, et réessaie 30 secondes un serveur « pas encore prêt ». Le journal de
  l'assistant (`docker compose -f compose.community.yaml logs installer`) porte le statut et le code d'erreur, sans mot
  de passe ni réponse du serveur. C'est donc un moyen de sonder des ports, réservé au détenteur du jeton : raison de
  plus pour ne pas exposer le port.
- **Blocage** : 10 jetons faux, d'où qu'ils viennent, bloquent la saisie du jeton 15 minutes, pour tous : le 10e jeton
  faux reçoit une réponse 429, puis, pendant 15 minutes, la saisie du jeton répond « bloqué », même avec le bon jeton ;
  une session déjà ouverte par un jeton valide continue son installation et ne perd rien. Tant que l'installation n'est
  pas lancée, `docker compose -f compose.community.yaml restart installer` lève le blocage et donne un nouveau jeton (et
  ferme les sessions ouvertes, qui ne vivent qu'en mémoire). Jamais après « Installer » : un redémarrage interrompt
  l'installation en cours et, une fois l'installation finie, fait perdre les codes de l'administrateur non affichés.
- **Fin d'installation visible** : tant que les codes de l'administrateur n'ont pas été affichés (15 minutes au plus),
  la page « Arc Seuil démarre… » de la porte dit à tout visiteur que les informations de l'administrateur n'ont pas
  encore été affichées, avec le lien `/install/done` ; elle ne donne aucun secret : seule la session de l'assistant qui
  a installé peut les afficher.
- **Page des codes** : l'ouvrir (lien, préchargement, aperçu de lien) n'a aucun effet ; les codes ne s'affichent qu'au
  clic sur le bouton (envoi protégé contre la falsification de requête, session qui a installé), une seule fois. La
  copie qui permet de remontrer la même page après un double clic reste en mémoire seulement, effacée après 30 secondes,
  au premier nouvel affichage et à la sortie de l'assistant.
- **Compression** : Thruster, devant l'assistant, compresse ses pages HTML, la page des codes comprise, dans un format
  que propose le navigateur (zstd ou gzip, par exemple) ; la page des codes ne reflète aucune donnée de la requête du
  navigateur, seulement les codes générés et ce que l'administrateur a saisi aux écrans précédents : pas d'attaque de
  type BREACH réaliste.

## Échec et relance

- **Erreur pendant l'installation** (écran 6) : la page dit l'étape en échec ; les détails techniques sont dans
  `docker compose -f compose.community.yaml logs installer` (jamais un mot de passe). Quand c'est la vérification de la
  base, refaite juste avant l'écriture, qui échoue (base devenue non vide, compte refusé, chiffrement impossible…), la
  page affiche aussi sa cause, avec le même message qu'à l'écran 2, par exemple « Base déjà utilisée : elle contient des
  tables. L'assistant n'installe jamais par-dessus des données. » Une commande en échec (`db:prepare`, `seuil:install`)
  n'a pas de cause à l'écran : seulement le renvoi aux journaux.
- **Installation interrompue** (`/config/seuil.env` présent, `/config/installed` absent, base non vide : coupure,
  conteneur arrêté pendant l'étape 6) : l'assistant refuse et, une fois le jeton saisi, affiche le message de
  reprise. Sur une installation NEUVE, sans aucune donnée à garder, repartez de zéro ; `down -v` SUPPRIME la base,
  les fichiers et les clés de cette installation :

  ```bash
  docker compose -f compose.community.yaml down -v
  docker compose -f compose.community.yaml up -d
  ```

  Avec un serveur MySQL existant, videz aussi (ou supprimez) les quatre bases `<nom>`, `<nom>_cache`,
  `<nom>_queue`, `<nom>_cable`. Si des données comptent, ne supprimez rien : restaurez la sauvegarde
  (`bin/community-restore`, ci-dessous).
- **Jeton perdu** : `docker compose -f compose.community.yaml logs installer` ; ou
  `docker compose -f compose.community.yaml restart installer` pour un nouveau jeton.
- **Arc Seuil reste sur « Arc Seuil démarre… »** : tant que la page des codes n'a pas été affichée une fois en entier,
  `web` garde sa page d'attente, au plus 15 minutes après l'installation, et cette page ajoute « Les informations de
  l'administrateur n'ont pas encore été affichées : ouvrez /install/done (si cette page ne répond pas, créez un accès de
  secours avec seuil:rescue_account). » Forme complète de la commande : `seuil:rescue_account[<identifiant>,<nom>]`
  (ci-dessous). Si l'assistant ne répond plus (arrêté), ce lien mène à une page d'attente sans lien qui dit : « Les
  informations de l'administrateur ne sont plus disponibles : créez un accès de secours avec seuil:rescue_account (voir
  la documentation). » Passé ces 15 minutes, l'assistant se ferme et Arc Seuil s'ouvre ; les codes non affichés sont
  perdus. Si l'assistant redémarre avant l'affichage des codes, il les note perdus, le dit dans son journal
  (`docker compose -f compose.community.yaml logs installer`) et Arc Seuil s'ouvre sans attendre ces 15 minutes. Sinon,
  `docker compose -f compose.community.yaml logs migrate web` dit ce qui est attendu (migrations en cours ou en échec).
- **`web` est « healthy » mais Arc Seuil ne s'ouvre pas** : « healthy » veut dire que `web` répond, pas qu'Arc Seuil est
  prêt ; pendant l'installation et les migrations, la page d'attente répond à `/up` par « installation en cours ». Arc
  Seuil est prêt quand `/up` répond 200 sans ce texte :
  `docker compose -f compose.community.yaml exec web curl -si http://127.0.0.1:8080/up`. Une fois l'installation finie
  et la page des codes passée (affichée, perdue ou ses 15 minutes écoulées : cette attente ne compte pas), si Arc Seuil
  n'est toujours pas prêt après `SEUIL_GATE_UNHEALTHY_AFTER` minutes (entier de 1 à 1440, sinon 15 ; dans
  l'environnement de la commande ou le fichier `.env` à côté de `compose.community.yaml`, puis
  `docker compose -f compose.community.yaml up -d`, qui recrée `web`), `/up` répond 503 et `web` passe « unhealthy »
  environ 2 minutes plus tard (8 sondes en échec, une toutes les 15 s). Ce délai part du premier `/up` reçu dans cet
  état (jusqu'à 15 s de retard) et repart de zéro à chaque redémarrage de `web`. Rien ne redémarre seul
  (`restart: unless-stopped` ne réagit pas à « unhealthy ») :
  `docker compose -f compose.community.yaml logs migrate web jobs` dit pourquoi.
- **Mot de passe ou TOTP de l'administrateur perdu** après l'installation :
  `docker compose -f compose.community.yaml exec web bin/rails "seuil:rescue_account[admin.local,Nom]"`
  (voir « Compte de secours » dans `docs/installation.md`).

## Sauvegarde et restauration

Mêmes garanties que `bin/backup` et `bin/restore` de la voie manuelle (ADR-0026) : archive chiffrée par `age` pour une
clé PUBLIQUE, signée par une clé du serveur, vérifiée avant toute écriture. Les commandes se lancent depuis le dossier
du clone, sur l'hôte (Docker et `bash` suffisent : `age` et `ssh-keygen` viennent de l'image).

Une fois, à l'installation, sur un poste HORS du serveur (gardez `cle-restauration.txt` hors ligne) :

```bash
age-keygen -o cle-restauration.txt
```

Puis sur le serveur (recopiez la clé publique affichée hors du serveur) :

```bash
bin/community-backup --init-signing-key
```

Ajoutez la clé publique `age1…` dans `/config/seuil.env` (`SEUIL_BACKUP_AGE_RECIPIENT='age1…'`, voir « Variables »
pour modifier ce fichier), ou donnez-la à chaque sauvegarde par `--recipient age1…`.

Chaque jour (cron) ; l'archive va dans `backups/arc-seuil-backup-<date>.tar.age`, avec ses fichiers `.sig` et
`.sha256` :

```bash
bin/community-backup
```

L'archive contient la base (données et files de tâches, photographie cohérente), les fichiers (`seuil_storage`) et
la configuration (`/config/seuil.env` avec les clés de chiffrement, `/config/installed`, et
`/migration/migration.env` avec les mots de passe du compte de migration et de root MySQL). Copiez l'archive et sa
signature hors du serveur.

**Ce qui passe en clair sur le serveur, et combien de temps.** La configuration (clés et mots de passe) jamais : elle
sort du conteneur par un tube vers `age` (`config.tar.age`) et la restauration la déchiffre de même, en tube, vers le
volume. La base (`database.sql`, données déchiffrables seulement avec les clés) et les fichiers (`storage.tar`, déjà
chiffrés) passent, comme avec `bin/backup`, par un dossier temporaire 0700 hors du dépôt : à la sauvegarde, du
vidage jusqu'au chiffrement de l'archive (quelques secondes à quelques minutes selon la taille) ; à la restauration,
du déchiffrement jusqu'à la fin de l'import. Le dossier est effacé à la sortie, même en cas d'erreur.

Restaurer, sur un serveur neuf ou après la perte des volumes (la restauration refuse une pile qui a déjà des volumes :
elle ne remplace jamais une installation). Clonez la même version, ou une plus récente ; `build` construit l'image
dont la restauration se sert pour vérifier et déchiffrer l'archive :

```bash
git clone <dépôt> arc-seuil && cd arc-seuil
docker compose -f compose.community.yaml build
bin/community-restore archive.tar.age --identity cle-restauration.txt --signer cle-signature.pub --check-only
bin/community-restore archive.tar.age --identity cle-restauration.txt --signer cle-signature.pub \
  --created-at <date affichée par --check-only> --yes
```

La clé age (`--identity`) ne doit donner aucun droit au groupe ni aux autres (`chmod 600`), sinon elle est refusée.

La restauration pose la configuration et les clés de l'archive, démarre MySQL s'il est fourni (comptes recréés avec
les mêmes mots de passe ; base externe : rien à démarrer, la base cible doit exister et être vide), importe la base, pose les fichiers, recrée les bases annexes, applique les migrations si le code est plus
récent, recrée les triggers d'ajout seul, vérifie le journal d'audit, le déchiffrement et les fichiers, puis démarre
Arc Seuil. L'assistant ne s'ouvre pas : l'installation restaurée est déjà terminée. Restaurée moins de 15 minutes
après l'installation d'origine (l'archive en garde l'heure), Arc Seuil attend la fin de ce délai avant de s'ouvrir.
Les réglages `DB_SSL_MODE` et `DB_SSL_CA` suivent `seuil.env` dans l'archive. Avec une base externe,
`bin/community-backup` et `bin/community-restore` les appliquent aussi à leurs propres connexions (`mysqldump` et
`mysql`, lancés dans un conteneur `migrate` éphémère avec `SEUIL_EXTERNAL_DATABASE=1`, sinon dans le conteneur `mysql`) :
« Exiger » donne `--ssl-mode=REQUIRED` ; « Vérifier le certificat » donne `--ssl-mode=VERIFY_IDENTITY` avec le fichier
fourni (`/run/seuil/db-ca.pem`, monté dans les deux) ou, sans fichier, les certificats du système de l'image utilisée
(`/etc/ssl/certs/ca-certificates.crt` pour `migrate`, `/etc/pki/tls/certs/ca-bundle.crt` pour `mysql`). La
restauration d'une archive de base externe ne démarre aucun MySQL local et prévient si `SEUIL_EXTERNAL_DATABASE=1`
manque (le `up -d` final en démarrerait un pour rien). Avant toute écriture, `--check-only` compris, elle se connecte à la base externe
avec le compte de migration de l'archive, dans le service `migrate` et donc sur le réseau de la pile, là où Arc Seuil
se connectera (sans rien monter de la pile ; les volumes vides que Compose crée pour l'occasion sont supprimés
aussitôt), et refuse, en disant pourquoi : base cible non vide ; journal binaire actif (défaut de MySQL 8.4, cas d'un
serveur neuf après un sinistre) sans `log_bin_trust_function_creators=1` ni `SUPER` pour le compte de migration, qui
ne pourrait pas recréer les triggers du journal d'audit (erreur 1419) : réglez
`SET PERSIST log_bin_trust_function_creators=1` sur le serveur, puis relancez. Base injoignable : `--check-only` le
signale et poursuit ; `--yes` refuse, sans rien écrire. Le fichier n'est lu qu'avec « Vérifier le certificat » ; ailleurs, il est
ignoré. Une valeur de `DB_SSL_MODE` autre que `required` ou `verify_identity`, ou de `DB_SSL_CA` autre que ce chemin,
est refusée avant la moindre connexion, quel que soit le mode ; la configuration de l'archive est lue comme une donnée,
jamais exécutée. La restauration refuse aussi des mots de passe MySQL que l'application ou MySQL refuseraient (de 32 à
200 caractères, 256 octets au plus, sans caractère de contrôle) et des noms de compte hors des règles de l'écran 2. Ces
refus tombent dès le contrôle, `--check-only` compris, avant toute écriture. `SEUIL_DB_CA_FILE` (dans le `.env` à côté
de `compose.community.yaml`) et le fichier de l'autorité ne sont pas dans l'archive : remettez-les avant la
restauration, dont le client s'en sert, puis qui démarre `migrate` et `web`.

## Mettre à jour

```bash
git pull
docker compose -f compose.community.yaml up -d
```

`up -d` reconstruit l'image depuis le clone mis à jour à chaque démarrage, depuis le cache (exemple mesuré sur une
machine d'essai : 5 images refaites en 21,4 s après une modification du code ; davantage si les dépendances ou le
Dockerfile changent). Ensuite, comme à l'installation : `migrate` efface son marqueur, applique les migrations
(`db:prepare` par le compte de migration, rôles intégrés tenus à jour) et écrit un marqueur à l'empreinte du nouveau
schéma ; `web` et `jobs` n'ouvrent la nouvelle version qu'une fois ce marqueur écrit.
