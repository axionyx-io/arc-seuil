# Arc Seuil

**Français** · [English](README.en.md)

Arc Seuil est une application web libre de **gestion des visiteurs** pour l'accueil des entreprises. Elle couvre le
kiosque sur tablette, la pré-annonce des visites avec de vraies invitations de calendrier, les badges, les présences
en temps réel, la liste d'évacuation et les colis. Plusieurs entités (sociétés d'un groupe, locataires d'un même
bâtiment) partagent une seule instance, et leurs données restent strictement isolées.

Ce dépôt contient **Arc Seuil Community** : l'édition auto-hébergée, sous licence AGPL-3.0, sur Ruby on Rails et
MySQL. Elle s'installe avec Docker et un **assistant d'installation web**, sans aucune commande Rails à taper.

---

## Sommaire

1. [En bref](#en-bref)
2. [Fonctionnalités](#fonctionnalités)
3. [Nouveautés de la V2](#nouveautés-de-la-v2)
4. [Installation](#installation)
5. [Premiers pas après l'installation](#premiers-pas-après-linstallation)
6. [Fonctionnement](#fonctionnement)
7. [Architecture](#architecture)
8. [Exploitation](#exploitation)
9. [Mise à jour](#mise-à-jour)
10. [Sauvegarde et restauration](#sauvegarde-et-restauration)
11. [Sécurité](#sécurité)
12. [Développement et tests](#développement-et-tests)
13. [Contribuer](#contribuer)
14. [Documentation](#documentation)
15. [Licence](#licence)

---

## En bref

| | |
|---|---|
| **Pour qui** | Réception, hôtes, service de sécurité et administrateurs d'une ou plusieurs entités |
| **Écrans** | Kiosque tablette (`/kiosk`), back-office (`/app`), pages du visiteur (`/visit/…`), API publique (`/api/v1`) |
| **Langues** | Français, allemand et anglais, dans l'interface, les e-mails et les PDF. Une langue s'ajoute avec ses seuls fichiers de traduction |
| **Pile** | Ruby 3.4 · Rails 8.1 · MySQL 8.4 LTS · Vue 3 + TypeScript (Vite) · Solid Queue, Solid Cache et Solid Cable sur MySQL (sans Redis) · Docker Compose |
| **Hébergement** | Votre serveur, derrière votre reverse proxy HTTPS. Aucun service tiers n'est obligatoire |
| **Tablettes** | iPad sous iPadOS 17.2 ou plus récent (Safari), installé comme application et verrouillé par l'Accès guidé |
| **Licence** | AGPL-3.0 |

---

## Fonctionnalités

### Kiosque d'accueil (tablette)

- **Arrivée d'un visiteur attendu** par le QR code de son invitation ou par son **adresse e-mail exacte**. Le kiosque
  ne propose jamais de liste de noms de visiteurs ni d'autocomplétion : on ne découvre pas qui est attendu en tapant
  trois lettres.
- **« Je suis déjà venu·e »** : le visiteur tape son e-mail et confirme « C'est bien moi ». Ses informations sont
  reprises. Il ne signe à nouveau que si un document est dû : jamais signé, modifié depuis, ou signature expirée.
- **Visiteur sans rendez-vous** : choix de la personne visitée par son nom (recherche d'hôte), puis le parcours de son
  type de visiteur.
- **Parcours par type de visiteur**, dessiné dans le back-office : formulaire, règlement à lire et signer au doigt,
  vidéo de consignes de sécurité, points à confirmer, photo, choix de l'hôte, Wi-Fi invité, étiquette de badge.
- **Salutation par le nom** à l'arrivée et au départ (« Bonjour Madame Exempla »), pour vérifier qu'il s'agit de la
  bonne personne.
- **Départ** par le QR code de sortie ou par l'e-mail. Le kiosque rappelle de rendre le badge et dit son numéro.
- **Continuer sur son téléphone** : un QR à usage unique (10 minutes) ouvre le même parcours sur le téléphone du
  visiteur.
- **Aucun compte à rebours affiché**. Le kiosque revient seul et sans bruit à l'accueil après 5 minutes d'inactivité.
  Il ne garde aucune donnée de visiteur : ses réponses ne sont jamais mises en cache.
- **Hors ligne** : la tablette affiche une page d'attente et reprend d'elle-même dès que le réseau revient. Une
  tablette prend une nouvelle configuration publiée à son retour à l'accueil, jamais pendant un visiteur.

### Visites et invitations

- **Pré-annonce** par l'hôte ou la réception : visiteurs uniques ou groupes, visites récurrentes, import d'un fichier,
  champs personnalisés par type, carnet d'adresses avec recherche par début de mot sur des données chiffrées.
- **Invitation = vrai rendez-vous de calendrier** (iCalendar `METHOD:REQUEST`) : elle s'ajoute à l'agenda Outlook ou
  Google du visiteur, avec la date, le lieu, l'hôte, le QR d'arrivée et les informations d'accès.
- **Pré-annonce depuis Outlook** : une invitation de réunion envoyée à la boîte dédiée d'Arc Seuil devient une
  proposition de visite, que l'hôte confirme. L'organisateur de la réunion doit être un collaborateur connu d'Arc
  Seuil, sinon l'invitation est ignorée.
- **Lien du visiteur** (réglable par entité) : lire et signer le règlement avant la venue, répondre au questionnaire,
  choisir de recevoir un **rappel par SMS**, ajouter le **pass Apple Wallet ou Google Wallet**, annuler.
- **Rappels** : e-mail, et SMS la veille si le visiteur l'a choisi. Le rappel planifié (avec l'heure du passage), ou
  la raison de son absence, est visible dans l'écran « Envois ».
- **Approbation** des visites pour les types qui l'exigent, par le responsable de l'hôte ou un rôle habilité, à
  quatre yeux : ni l'hôte ni l'auteur de la demande n'approuvent.
- **Modification et annulation** avec notification du visiteur (mise à jour du rendez-vous dans son agenda). Une visite
  datée d'un jour passé est signalée à la saisie, et le serveur refuse de déplacer une visite dans le passé.

### Accueil et présences

- **Registre du jour** et vue **« Sur site »** en temps réel (WebSocket, avec repli automatique en interrogation).
- **Badges** : au choix de l'entité, un **numéro de badge** saisi par la réception, ou un contrôle d'accès relié
  (connecteur dormakaba Exos 9300). Le numéro figure au registre, sur la liste d'urgence et au départ.
- **Étiquettes de badge** imprimées depuis le navigateur ou par une imprimante d'étiquettes.
- **Wi-Fi invité** : phrase du jour, ou accès personnel envoyé par e-mail ou par SMS.
- **Départ automatique** à l'heure réglée, **absents** marqués en fin de journée, alertes de **dépassement**.
- **Colis** : réception, avis à l'hôte (la réception en copie, un seul e-mail), relances, remise.

### Urgence et évacuation

- **Liste d'évacuation** en direct par site : visiteurs présents et employés déclarés sur le site, sans pointage.
- **Évacuation** lancée par un appui long (réelle ou exercice), **appel nominal** aux points de rassemblement sur
  tablette ou téléphone, clôture avec confirmation.
- **PDF de la liste** et **rapport après évacuation**, avec les noms en écriture latine, grecque, cyrillique, arabe
  et hébraïque (de droite à gauche) ou en idéogrammes. Les idéogrammes
  s'impriment avec l'image Docker fournie, qui embarque la police ; en installation manuelle, prévoir une police CJK
  (`SEUIL_PDF_CJK_FONT`), sinon le caractère sort « ? » et c'est signalé en tête du PDF.
- **Copie hors ligne chiffrée** sur les postes de la sécurité, lisible si le serveur ne répond plus.
- Sur un **site partagé**, la sécurité voit tout le site pendant une évacuation ouverte, et seulement à ce moment-là.

### Studio de la tablette et contenus

- **Éditeur graphique des parcours** : chaque type de visiteur a son parcours, dessiné en étapes et embranchements.
  On ajoute, glisse, annule et rétablit, puis on publie.
- **Éditeur visuel de l'écran d'accueil** : tablette simulée en paysage ou en portrait, gabarits, blocs déplaçables à
  la souris, au doigt et au clavier. Un bloc « Texte » a son compteur, et les couleurs illisibles sur le fond sont
  barrées avec leur raison.
- **Enregistrer n'est pas publier** : publication maintenant, dans un délai, ou à une heure choisie, avec une heure
  creuse proposée. La tablette ne change qu'à l'heure dite. On peut annuler la publication ou revenir à une version.
- **Éditeur de texte riche, façon Word**, pour tous les textes personnalisables : règlements, e-mails,
  confidentialité, consignes de sécurité, textes des sites et du Studio. Titres, listes, gras, italique, tableaux,
  images et variables (nom du visiteur, de l'hôte, du site…), en français, allemand et anglais.
- **Import d'un PDF** dans un éditeur : le texte, les titres, les listes, les tableaux et les images sont repris et
  restent modifiables. Le PDF et le résultat s'affichent côte à côte, avec le pourcentage de texte repris et les zones
  à vérifier. Rien n'est remplacé sans confirmation.

### Administration

- **Entités, sites, types de visiteurs, formulaires, règlements versionnés**, textes des e-mails par langue,
  paramètres de l'entité : signature avant la venue, pass Wallet, mode de badge.
- **Rôles** : quatre rôles intégrés (administrateur, réceptionniste, sécurité, hôte) et des rôles personnalisés à
  permissions fines. Attribution par personne ou par groupe de l'annuaire, sans élévation possible.
- **Annuaire** Active Directory ou LDAP synchronisé toutes les heures, avec garde-fous. **Connexion unique**
  Microsoft Entra ID / OIDC ou SAML. **Double authentification** (TOTP).
- **Kiosques** : activation par un code à usage unique, suivi, alerte de tablette muette, révocation, aperçu du
  parcours sans rien créer.
- **Statistiques** sans donnée personnelle, **exports programmés** par e-mail, **webhooks** signés, **jetons d'API**.
- **Conservation des données** par entité, purge nocturne avec aperçu, **demandes des personnes** (accès, effacement).
- **Liste de surveillance** par entité, contrôlée à la pré-annonce et à l'arrivée, avec une réponse identique qu'il
  y ait une correspondance ou non.

### Intégrations

Chaque intégration est un **adaptateur** choisi dans la configuration. Un domaine non relié vaut `none` et s'affiche
comme tel, jamais comme connecté.

| Domaine | Connecteurs |
|---|---|
| Annuaire | LDAP, Active Directory, OIDC ; `none` (comptes locaux de secours seulement) |
| Connexion unique | OIDC (dont Microsoft Entra ID), SAML |
| Contrôle d'accès | dormakaba Exos 9300 (contrat à confirmer avec le fournisseur), ou numéro de badge saisi |
| Messagerie | SMTP, Microsoft 365, avec un transport de secours ; boîte des invitations entrantes (IMAP) |
| SMS | passerelle SMS (rappels, Wi-Fi) |
| Wi-Fi invité | phrase du jour (sans système relié), UniFi (contrat à confirmer) |
| Impression | navigateur, imprimante d'étiquettes |
| Notifications | Microsoft Teams |
| Intranet | annonce des visites d'entreprise (webhook) |
| Pass visiteur | Apple Wallet, Google Wallet |

Le réglage de chaque connecteur est dans [docs/installation.md](docs/installation.md).

---

## Nouveautés de la V2

La V2 reprend les dix-huit demandes issues de l'usage réel de la version 1.0 :

| # | Évolution |
|---|---|
| 1 | Le pointage des employés quitte le kiosque. Les employés déclarés sur un site figurent sur la liste d'urgence |
| 2 | « Je suis déjà venu·e » : reconnaissance par l'e-mail, sans nouvelle signature tant que rien n'est dû |
| 3 | Plus aucune recherche de visiteur par nom au kiosque : QR code ou adresse e-mail exacte. La recherche d'hôte par nom reste |
| 4 | Salutation nominative (civilité et nom) à l'arrivée et au départ |
| 5 | Plus de compte à rebours visible ; retour discret à l'accueil après 5 minutes |
| 6 | Invitation sous forme de vrai rendez-vous de calendrier |
| 7 | Signature du règlement avant la venue : activable par entité |
| 8 | Pass Wallet : activable par entité |
| 9 | Rappel SMS : le rappel planifié, ou la raison de son absence, est visible dans l'écran « Envois » |
| 10 | Jeu de démonstration revu |
| 11 | Colis : un seul e-mail, adressé à l'hôte, avec la réception en copie |
| 12 | Boutons alignés sur leurs champs dans tout le back-office |
| 13 | Badge : contrôle d'accès relié ou numéro de badge saisi par la réception |
| 14 | Éditeur graphique des parcours du kiosque par type de visiteur |
| 15 | Éditeur de texte riche façon Word pour tous les textes personnalisables |
| 16 | Import d'un PDF dans l'éditeur, mise en page reprise, résultat retouchable |
| 17 | Éditeur visuel de l'écran d'accueil de la tablette (glisser-déposer, tablette simulée) |
| 18 | Enregistrer puis publier : maintenant, après un délai ou à une heure choisie, avec proposition d'heure creuse |

Après la livraison, la V2 a reçu des finitions : la date passée d'une visite est signalée, l'heure prévue d'un rappel
est donnée, et un refus pour trop de tentatives dit combien de minutes attendre, dans le back-office et les pages
du visiteur. Le détail est dans
[CHANGELOG.md](CHANGELOG.md).

---

## Installation

### Prérequis

- Un serveur Linux (ou macOS, ou Windows avec WSL2) avec **Docker 24 ou plus récent et Compose v2**. Aucun Ruby ni
  Node n'est nécessaire sur la machine.
- 2 Go de mémoire libre et 5 Go de disque.
- `bash` sur l'hôte pour `bin/community-backup` et `bin/community-restore`.
- Pour la production : un nom d'hôte, un reverse proxy HTTPS (TLS 1.2 au moins) et un serveur SMTP.
- Pour un serveur MySQL existant : un mot de passe de 32 caractères au moins pour chacun des deux comptes MySQL
  (applicatif et migration), jamais une valeur d'exemple ; pour en générer un : `openssl rand -hex 32`.

### Installation par l'assistant (recommandée)

L'installation se fait comme celle d'un WordPress : on récupère le code, on lance les conteneurs, puis une page web
guide le reste. Aucune commande Rails n'est à taper.

```bash
git clone <adresse-du-dépôt> arc-seuil && cd arc-seuil
docker compose -f compose.community.yaml up -d
docker compose -f compose.community.yaml logs installer
```

`up -d` est la seule commande à taper (image, secrets, base, assistant) ; `logs installer` affiche le jeton
d'installation.

Ouvrez ensuite **http://localhost:8080/install** sur le serveur, ou par un tunnel SSH
(`ssh -L 8080:localhost:8080 serveur`). Collez le jeton, puis suivez les écrans. Pour un nouveau jeton :
`docker compose -f compose.community.yaml restart installer`.

Les écrans :

| # | Écran | Ce qu'on y fait |
|---|---|---|
| 1 | Jeton d'installation | Langue (français, Deutsch, English) et jeton lu dans les journaux du service `installer` |
| 2 | Base de données | « MySQL fourni (recommandé) », sans rien à saisir, ou « Serveur MySQL existant » (hôte, port, base, compte applicatif, compte de migration). **Tester la connexion** est obligatoire : serveur joignable, comptes acceptés, MySQL 8.0 ou plus, compte applicatif sans droit de structure, base vide. Serveur existant : « Chiffrement de la connexion », « Exiger (par défaut) », « Vérifier le certificat » ou « Désactivé (réseau de confiance seulement) » ; pour « Vérifier le certificat », l'autorité est le fichier désigné par `SEUIL_DB_CA_FILE` (`.env` à côté du fichier compose, hors archive), sinon les certificats du système |
| 3 | Adresse publique | L'adresse des utilisateurs, par exemple `https://accueil.exemple.ch` |
| 4 | Première entité et administrateur | Nom et identifiant de l'entité, identifiant et nom de l'administrateur : un compte de secours local avec double authentification, dont le mot de passe est généré |
| 5 | Messagerie (facultative) | Serveur SMTP, ou « Passer » pour la régler plus tard |
| 6 | Récapitulatif et installation | « Installer » : bases, schéma, rôles intégrés, entité, administrateur, en une à deux minutes |
| 7 | Installation terminée | Dernière page de l'assistant. Elle montre d'abord « Elles ne s'affichent qu'une fois : préparez de quoi les noter. » et le bouton « Afficher les informations de l'administrateur » ; au clic s'affichent le mot de passe, le QR code de double authentification et les codes de secours de l'administrateur, **une seule fois** : ne rechargez pas cette page. Ouvrir la page sans cliquer n'affiche ni ne consomme rien. Un second envoi du même bouton dans les 30 secondes (double clic, ou rechargement qui renvoie le formulaire) remontre la même page, tant que l'assistant n'a pas passé la main à Arc Seuil ; au-delà, depuis un autre onglet ou après un nouvel affichage de la page, ces informations ne sont plus montrées (« Les informations de l'administrateur ont déjà été affichées, dans un autre onglet ou plus tôt dans celui-ci. ») ; la page donne alors la commande de secours et le bouton vers l'adresse ; si la page ne s'est pas affichée en entier (connexion coupée), les codes sont perdus de même. Sans affichage de la page des codes, l'assistant se ferme 15 minutes après la fin de l'installation et Arc Seuil s'ouvre ; des codes non affichés sont perdus. Si l'assistant a redémarré avant leur affichage, ils sont perdus de même et Arc Seuil s'ouvre sans attendre ces 15 minutes. Tant que les codes attendent, la page « Arc Seuil démarre… » ajoute « Les informations de l'administrateur n'ont pas encore été affichées : ouvrez /install/done (si cette page ne répond pas, créez un accès de secours avec seuil:rescue_account). » ; si l'assistant est arrêté, ce lien mène à une page d'attente sans lien qui dit : « Les informations de l'administrateur ne sont plus disponibles : créez un accès de secours avec seuil:rescue_account (voir la documentation). » Perdus, ou oubliés plus tard : `docker compose -f compose.community.yaml exec web bin/rails "seuil:rescue_account[<identifiant>,<nom>]"`, forme complète dans [docs/installation-assistant.md](docs/installation-assistant.md) (la page des codes la donne remplie). Puis l'adresse à ouvrir, exactement celle de l'étape 3 (toute autre est refusée) ; « Ouvrir Arc Seuil » y mène directement, prête dans une minute environ. Après le clic, la page « Arc Seuil démarre… » s'affiche et se recharge seule. |

L'assistant **génère lui-même tous les secrets** (clés de chiffrement, clé de session, mots de passe MySQL) dans les
volumes `seuil_config` et `seuil_migration` : aucun ne vous est demandé, aucun n'est affiché. Une fois l'installation
terminée, il **se verrouille** : `/install` ne répond plus, et il refuse toujours d'écrire dans une base qui contient
déjà des tables.

> **Sauvegardez les volumes `seuil_config` et `seuil_migration` avec la base.** Le premier porte les clés de
> chiffrement : sans elles, les données chiffrées (noms, e-mails, signatures) sont illisibles. Le second porte les
> comptes MySQL. Voir [Sauvegarde et restauration](#sauvegarde-et-restauration).

Le port (`8080`, sur la boucle locale par défaut), les variables écrites, le verrouillage et la reprise après une
installation interrompue sont décrits dans [docs/installation-assistant.md](docs/installation-assistant.md).

### Mise en production

Après l'assistant, il reste à exposer l'application et à relier votre système d'information :

- un **reverse proxy HTTPS** sur le même hôte, devant le port `8080` (Nginx, Caddy…), avec TLS 1.2 au moins et un
  plafond de taille des requêtes ([docs/installation.md](docs/installation.md#production-community)) ;
- l'**adresse publique** donnée à l'écran 3 : en production, toujours une adresse `https://` ; `http://` seulement
  pour un essai en réseau local. Seuls ce nom d'hôte et ceux de `SEUIL_EXTRA_HOSTS` sont servis ;
- les **connecteurs** (annuaire, contrôle d'accès, SMS, Wi-Fi…) : ajoutez leurs variables dans `/config/seuil.env`
  avec `bin/seuil-config`, par le service `config` (`web` monte ce fichier en lecture seule), puis redémarrez `web`
  et `jobs` :

  ```bash
  docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set CLE=valeur [CLE=valeur…]
  docker compose -f compose.community.yaml restart web jobs
  ```

  `set CLE=valeur` sert aux clés ordinaires ; seules les clés connues sont acceptées. Un **secret** (mot de passe,
  jeton, clé d'API, ou URL de webhook ou de flux qui porte sa signature : `SMTP_PASSWORD`, `LDAP_BIND_PASSWORD`,
  `TEAMS_WORKFLOW_URL`, `SEUIL_INTRANET_WEBHOOK_URL`…) se donne TOUJOURS par l'entrée standard, jamais en
  argument (`bin/seuil-config` le refuse). Tapé à la main, sans `-T` : la valeur est demandée, saisie masquée :

  ```bash
  docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set LDAP_BIND_PASSWORD
  ```

  Depuis un script, avec `-T`, la valeur arrive par un tube ou un fichier (un fichier garde le secret en clair sur le
  disque : effacez-le ensuite) :

  ```bash
  docker compose -f compose.community.yaml run --rm --no-deps -T config bin/seuil-config set LDAP_BIND_PASSWORD < fichier
  ```

  Une valeur vide est refusée pour un secret (pour le retirer : `unset`).

  Détails : [docs/installation-assistant.md](docs/installation-assistant.md#variables).
  Les noms et réglages de chaque connecteur sont dans [docs/installation.md](docs/installation.md). En production, aucun
  connecteur simulé (`fake`) n'est accepté : l'application refuse de démarrer et nomme le domaine en cause.

Une installation manuelle, sans l'assistant (image propre, Kamal, fichier `.env.production.example`), reste possible :
voir [docs/installation.md](docs/installation.md#production-community).

### Évaluation et développement

Pour essayer Arc Seuil avec des données fictives (sociétés Acme SA et Globex SA), sans l'assistant :

```bash
git clone <adresse-du-dépôt> arc-seuil && cd arc-seuil
bin/setup
bin/dev
```

`bin/setup` prépare les images, les secrets locaux (`.env`), les dépendances, la base MySQL et les données de
démonstration ; `bin/dev` démarre Arc Seuil sur http://localhost:3400 (kiosque : `/kiosk`, back-office : `/app`, API :
`/api/docs`).

Comptes de démonstration (annuaire factice `db/seeds/directory.yml`) :

| Identifiant | Entité | Rôle |
|---|---|---|
| b.keller | Acme SA | Administrateur (et hôte) |
| a.martin | Acme SA | Réception (et hôte) |
| c.rossi | Acme SA | Sécurité |
| d.favre | Acme SA | Hôte |
| f.dubois | Globex SA | Administrateur |
| h.rochat | Globex SA | Réception (et hôte) |
| g.meier | Globex SA | Hôte |

Mots de passe : `acme-demo-password` pour Acme SA, `globex-demo-password` pour Globex SA. Les e-mails envoyés sont
capturés par Mailpit sur http://localhost:3425. Ces comptes n'existent qu'en développement : en production, aucune
donnée fictive n'est écrite et l'annuaire factice est refusé.

---

## Premiers pas après l'installation

Connectez-vous à `/app` avec le compte administrateur de secours, puis, dans cet ordre :

1. **Entité** : langues, texte de confidentialité, réglages des liens envoyés au visiteur et des badges.
2. **Annuaire et rôles** : raccordez l'annuaire, associez ses groupes aux rôles, lancez une synchronisation.
3. **Sites** (adresse, fuseau horaire, textes d'accueil, plans) et **types de visiteurs** (formulaire, parcours).
4. **Règlements** (rédigés dans l'éditeur ou importés d'un PDF), **textes des e-mails**, **conservation des données**.
5. **Studio de la tablette** : écran d'accueil et parcours, puis publication.
6. **Kiosques** : donnez le « Nom de la tablette » et son site, « Enregistrer la tablette », puis « Générer un code »
   sur sa ligne ; ouvrez `https://<votre-hôte>/kiosk` sur l'iPad, tapez le code, ajoutez la page à l'écran d'accueil
   et verrouillez par l'Accès guidé. Testez avec l'aperçu du parcours avant d'ouvrir l'accueil.

Le guide de chaque écran est dans [docs/administration.md](docs/administration.md). Les guides de la réception, de
l'hôte et de la sécurité sont dans [docs/utilisateur/](docs/utilisateur/).

---

## Fonctionnement

### Entités, sites et partage

Une **entité** est une société (ou un locataire) : elle a ses utilisateurs, ses visiteurs, ses règlements, ses
réglages et son journal. Un **site** est un lieu d'accueil avec son fuseau horaire. Un site peut être **partagé**
entre plusieurs entités, par exemple le hall d'un immeuble : chaque entité y garde ses données. Les lectures entre
entités sont limitées à un registre commun (si chaque entité l'active) et à la liste complète du site pendant une
évacuation ouverte.

### Une visite, du début à la fin

1. L'hôte **pré-annonce** la visite (back-office, Outlook ou API). Le serveur vérifie la liste de surveillance en
   tâche de fond et envoie l'**invitation de calendrier**.
2. Le visiteur reçoit le rendez-vous. Selon les réglages de l'entité, il peut **signer le règlement**, répondre au
   questionnaire, choisir le **rappel SMS** et ajouter le **pass Wallet**.
3. Le jour venu, il se présente au **kiosque** (QR ou e-mail) et suit le **parcours de son type**. L'arrivée est
   enregistrée, l'hôte est prévenu (e-mail ou Teams), le badge, l'étiquette et le Wi-Fi sont remis.
4. Il apparaît au **registre**, dans la vue **« Sur site »** et sur la **liste d'évacuation**.
5. Il **part** par le kiosque, ou il est sorti à l'heure réglée. Les données sont **purgées** à l'échéance fixée par
   l'entité. Les statistiques gardent des agrégats sans donnée personnelle.

### Rôles et permissions

Chaque écran et chaque action reposent sur des **permissions fines**, regroupées dans quatre rôles intégrés :

- **Administrateur** : tout, sauf la lecture des carnets personnels des hôtes ;
- **Réceptionniste** : visites, carnet, badges, présences, évacuation ;
- **Sécurité** : consultation de toutes les visites, présences, évacuation et export de la liste d'urgence, liste de
  surveillance, ses propres actions dans le journal ;
- **Hôte** : ses propres visites.

Un rôle personnalisé ne peut jamais donner plus que ce que détient celui qui le crée ou l'attribue. Une entité garde
toujours au moins un administrateur actif. Le serveur reste le seul juge des droits : une adresse tapée à la main
dans le navigateur affiche « Cet écran n'est pas accessible avec votre rôle. ».

### Heures et fuseaux

Toutes les heures sont saisies et affichées dans le **fuseau du site**. Les tâches de fin de journée (départ
automatique, absents) tournent à l'heure du site. Un écran qui compare à « maintenant » prend l'heure du serveur,
jamais celle du poste.

### Tâches de fond

Les tâches planifiées tournent dans Solid Queue (conteneur `jobs`), sans Redis :

| Tâche | Fréquence |
|---|---|
| Synchronisation de l'annuaire | toutes les heures |
| Rappels de visite | toutes les 15 minutes |
| Départs automatiques, dépassements, fin des badges | toutes les 5 minutes |
| Absents de la journée | toutes les 15 minutes |
| Visites récurrentes | chaque nuit (2 h) |
| Statistiques, puis purge de conservation | chaque nuit (3 h et 3 h 30) |
| Exports programmés | chaque matin (6 h) |
| Relances des colis | toutes les heures |
| Invitations reçues par e-mail (Outlook) | toutes les 5 minutes |
| Publications planifiées du Studio | chaque minute |

---

## Architecture

```
            Tablette (Safari)      Navigateur (back-office)      Téléphone du visiteur      Système tiers
                   │                         │                             │                       │
                 /kiosk                     /app                        /visit/…                 /api/v1
                   └──────────────┬──────────┴─────────────────────────────┴───────────────────────┘
                                  │  HTTPS (votre reverse proxy)
                        ┌─────────▼─────────┐        ┌──────────────────────────┐
                        │  web : Rails 8.1  │◄──────►│  jobs : Solid Queue      │
                        │  + Vue 3 (Vite)   │        │  (tâches, e-mails, sync) │
                        └─────────┬─────────┘        └────────────┬─────────────┘
                                  │                               │
                        ┌─────────▼───────────────────────────────▼─────────┐
                        │ MySQL 8.4 : données, files, cache, temps réel     │
                        └───────────────────────────────────────────────────┘
                                  │ adaptateurs (toujours en tâche de fond)
               Annuaire · SMTP/M365 · SMS · contrôle d'accès · Wi-Fi · Teams · Wallet
```

- **Quatre espaces**, chacun avec son application Vue et ses règles d'accès : `/kiosk` (jeton d'appareil),
  `/app` (session de l'annuaire, de la connexion unique ou d'un compte de secours, autorisations Pundit),
  `/api/v1` (jeton Bearer par entité, OpenAPI 3 sur `/api/docs`) et `/visit/:token` (lien signé).
- **Multi-entités** : chaque table métier porte `tenant_id`. L'isolation est imposée par le modèle
  (`acts_as_tenant`) et vérifiée par une suite de tests qui rejoue chaque route avec les identifiants d'une autre
  entité.
- **Adaptateurs** : chaque intégration a une interface, un connecteur simulé pour les tests et des connecteurs
  réels. Les effets extérieurs d'une arrivée (e-mail, badge, Wi-Fi, étiquette) partent en tâche de fond ; les rares
  appels faits pendant une requête (recherche d'hôte, connexion) ont un délai borné.
- **Journal d'audit** en ajout seul, chaîné par empreintes et ancré : des triggers MySQL n'y acceptent que l'ajout,
  et la vérification de la chaîne détecte toute modification.
- **Temps réel** par Action Cable (Solid Cable), sans donnée dans le signal : le client relit en HTTP.
- **Deux comptes MySQL** : l'application n'a que les droits de lecture et d'écriture des lignes. Les migrations
  utilisent un compte séparé.

Le détail est dans [docs/architecture.md](docs/architecture.md) et les décisions dans [docs/adr/](docs/adr/).

---

## Exploitation

- **Conteneurs** : `web` (application), `jobs` (tâches de fond), `mysql`. Avec l'assistant, `config`, `installer` et
  `migrate` s'y ajoutent pour la préparation et les migrations (rôles détaillés dans
  [docs/installation-assistant.md](docs/installation-assistant.md)). Les journaux sont en JSON sur la sortie standard.
- **Sondes** : `GET /up` (publique, pour le reverse proxy et l'orchestrateur) et `GET /up/jobs` (état des files de
  tâches, protégée par le jeton `SEUIL_OPS_TOKEN`).
- **Mode dégradé** : aucun service extérieur n'est sur le chemin d'une arrivée ni de la liste d'urgence. Si
  l'annuaire, la messagerie, le contrôle d'accès ou le Wi-Fi tombe, l'accueil continue : la recherche d'hôte passe
  par la copie locale de l'annuaire, et les e-mails, badges et accès Wi-Fi sont relancés en tâche de fond.
- **Montée en charge** : plusieurs conteneurs `web` derrière le proxy, sur la même base.
- **Tablettes** : suivies dans « Kiosques ». Une tablette muette déclenche une alerte.

Tout est décrit dans [docs/exploitation.md](docs/exploitation.md).

---

## Mise à jour

Sauvegardez d'abord (voir [Sauvegarde et restauration](#sauvegarde-et-restauration)), puis (`git pull`, ou
`git checkout <version>` pour une version précise) :

```bash
cd arc-seuil
git pull
docker compose -f compose.community.yaml up -d
```

`up -d` reconstruit l'image depuis le code mis à jour à chaque démarrage, depuis le cache (exemple mesuré sur une
machine d'essai : 5 images refaites en 21,4 s après une modification du code ; davantage si les dépendances ou le
Dockerfile changent). Le service `migrate` applique les migrations avec le compte de migration, et `web` et `jobs`
n'ouvrent la nouvelle version qu'une fois le schéma à jour. Chaque migration enchaîne la synchronisation des rôles : les
permissions ajoutées par une nouvelle version rejoignent les rôles intégrés. Rien n'est jamais retiré, et les rôles
personnalisés restent tels quels. Lisez [CHANGELOG.md](CHANGELOG.md) avant de mettre à jour : les changements de
comportement y sont signalés.

---

## Sauvegarde et restauration

Une sauvegarde d'Arc Seuil contient la base MySQL, les fichiers (déjà chiffrés sur le disque) et **les clés** : sans
elles, les données chiffrées et les QR code en cours sont perdus. L'archive est **chiffrée** par une clé publique
*age*, dont la clé privée reste hors du serveur : le serveur écrit des sauvegardes qu'il ne peut pas relire. Elle est
aussi **signée** par une clé du serveur.

**Installation par l'assistant** :

- **`bin/community-backup`** sauvegarde la base, les fichiers et la configuration des volumes `seuil_config` et
  `seuil_migration` (clés et mots de passe compris), à lancer chaque jour ;
- **`bin/community-restore`** vérifie d'abord l'archive (`--check-only`), puis restaure sur un serveur neuf ou après
  la perte des volumes. Il ne remplace jamais une installation existante. La clé age de restauration ne doit
  donner aucun droit au groupe ni aux autres (`chmod 600`), sinon elle est refusée.

Clés à créer une fois, planification et commandes complètes :
[docs/installation-assistant.md](docs/installation-assistant.md#sauvegarde-et-restauration).

**Installation manuelle** (fichier `.env` à la racine) :

- **`bin/backup`** fait la sauvegarde quotidienne de la base, de `storage/` et du `.env` ;
- **`bin/restore`** restaure sur une instance neuve, après vérification de la signature ;
- **`bin/restore-check`** fait une restauration d'essai, à jouer chaque trimestre, qui prouve que les sauvegardes se
  relisent.

Clés, planification et restauration pas à pas : [docs/exploitation.md](docs/exploitation.md#sauvegardes-disp-05).

---

## Sécurité

- **Données personnelles chiffrées** en base (noms, e-mails, téléphones, signatures). La recherche passe par des
  jetons dérivés, jamais par le texte en clair. Aucun identifiant séquentiel dans les URL.
- **Isolation des entités** vérifiée route par route par la suite de tests. **Journal d'audit** à preuve d'altération
  (toute modification est détectée) pour toute action sensible :
  connexions, rôles, exports, liste de surveillance, purges, lectures entre entités.
- **Authentification** : annuaire, connexion unique OIDC ou SAML, double authentification TOTP. Les comptes de
  secours sont verrouillés après 10 échecs, et les autres administrateurs sont prévenus.
- **Limites de débit** sur la connexion, le kiosque, les liens des visiteurs et l'API. Le refus dit combien de
  minutes attendre dans le back-office et les pages du visiteur ; la tablette dit de patienter quelques secondes.
- **QR et liens** : jetons chiffrés (AES-256-GCM), une clé par usage, avec une date d'expiration.
- **Navigateur** : Content Security Policy sans script en ligne, HSTS, cookies sécurisés, hôtes servis en liste
  blanche.
- **Production** : refus de démarrer avec un secret manquant, faible ou d'exemple, ou avec un connecteur simulé.
- **Chaîne d'outils** : Brakeman, bundler-audit et `npm audit` dans l'intégration continue. Toute alerte de gravité
  modérée ou plus bloque l'intégration.

### Sécurité de l'assistant

- Laissez `SEUIL_BIND_ADDRESS` à `127.0.0.1` (valeur par défaut) sauf besoin : l'assistant n'est pas fait pour être
  joignable depuis un réseau public. Il tourne de son démarrage jusqu'à la fin de l'installation, puis 15 minutes au
  plus, et ne sert plus ensuite : relancé par `up -d`, il sort aussitôt, sans afficher de jeton.
- L'assistant et la page « Arc Seuil démarre… » de sa porte (503) refusent, par `Permissions-Policy`, les 17 fonctions
  du navigateur qu'ils nomment (caméra, micro, position, paiement…). L'assistant ne pose pas HSTS : TLS et HSTS sont
  ceux de votre reverse proxy.
- Le jeton d'installation s'affiche dans le journal du conteneur `installer` : qui lit les journaux Docker du serveur
  peut l'obtenir (un tel accès vaut déjà presque celui de root).
- Le détenteur du jeton peut faire tester par « Tester la connexion » n'importe quelle adresse TCP joignable depuis
  l'assistant (un message par classe, jamais la réponse du serveur) : n'exposez pas son port.
- 10 jetons faux bloquent la saisie du jeton 15 minutes, pour tous, même avec le bon jeton ; une installation déjà
  commencée continue.
- Tant que les codes de l'administrateur n'ont pas été affichés (15 minutes au plus), la page « Arc Seuil démarre… »
  montre à tout visiteur qu'une installation vient de finir.

Détails : [docs/installation-assistant.md](docs/installation-assistant.md).

Pour signaler une vulnérabilité : [SECURITY.md](SECURITY.md). N'ouvrez pas de ticket public.

---

## Développement et tests

```bash
bin/dc bin/rails console
bin/dc bin/rspec
docker compose --profile ci run --rm ci
```

Dans l'ordre : la console Rails dans le conteneur ; les tests Ruby (modèles, requêtes, système avec Playwright) ;
l'intégration continue complète (`bin/ci`).

`bin/ci` est la source unique de l'intégration continue :

- analyse statique : RuboCop, ESLint, Prettier, vue-tsc ;
- traductions : parité des trois langues ;
- sécurité : Brakeman, audits des dépendances ;
- tests : Vitest pour le front, RSpec pour le serveur, specs système Playwright, dont des parcours d'iPad émulé au
  doigt et l'accessibilité WCAG 2.1 AA avec axe-core ;
- isolation des entités, concurrence, charge réduite ;
- couverture de code de 85 % au moins.

Règles de travail (migrations et `db/structure.sql`, ajout d'une langue, conventions) :
[docs/developpement.md](docs/developpement.md).

---

## Contribuer

Les contributions sont bienvenues : lisez [CONTRIBUTING.md](CONTRIBUTING.md) et le
[code de conduite](CODE_OF_CONDUCT.md). En résumé :

- une branche et une demande de fusion par sujet, avec ses tests ;
- `bin/ci` vert avant de proposer ;
- code et identifiants en anglais, interface en français, allemand et anglais ;
- exemples avec les sociétés fictives Acme SA et Globex SA, jamais de client réel, de secret ni d'adresse interne.

---

## Documentation

| Document | Contenu |
|---|---|
| [docs/installation-assistant.md](docs/installation-assistant.md) | Assistant d'installation : écrans, variables, verrouillage, reprise, mise à jour, sauvegarde |
| [docs/installation.md](docs/installation.md) | Configuration, connecteurs, installation manuelle, production, tablettes |
| [docs/exploitation.md](docs/exploitation.md) | Sauvegardes, restauration, supervision, tâches, mode dégradé |
| [docs/administration.md](docs/administration.md) | Administration d'une entité, écran par écran |
| [docs/utilisateur/](docs/utilisateur/) | Guides de la réception, de l'hôte et de la sécurité, procédure papier de secours |
| [docs/api.md](docs/api.md) | API publique : jetons, routes, erreurs, webhooks |
| [docs/migration-saas.md](docs/migration-saas.md) | Reprise du carnet d'adresses et des règlements d'une autre solution |
| [docs/architecture.md](docs/architecture.md) | Architecture et modèle de données |
| [docs/adr/](docs/adr/) | Décisions d'architecture |
| [docs/securite/](docs/securite/) | Conformité aux exigences de sécurité, matrice des routes, test d'intrusion |
| [docs/developpement.md](docs/developpement.md) | Règles de développement |
| [CHANGELOG.md](CHANGELOG.md) | Évolutions par version |

La documentation détaillée est rédigée en français.

---

## Licence

Arc Seuil Community est distribué sous la licence **GNU Affero General Public License v3.0** : voir
[LICENSE](LICENSE). Si vous modifiez Arc Seuil et le proposez à d'autres par le réseau, vous devez leur donner accès
au code source de votre version. Les composants tiers de l'image et leurs licences : [NOTICE.md](NOTICE.md).

© Axionyx Sàrl et les contributeurs.
