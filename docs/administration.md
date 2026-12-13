# Guide d'administration d'Arc Seuil

Ce guide s'adresse à l'**administrateur d'une entité** (une société du groupe, un locataire du bâtiment) dans le
back-office d'Arc Seuil (`/app`). Il décrit chaque écran et chaque réglage que ce rôle voit, dans l'ordre d'une mise
en service, avec une capture de chaque écran.

Hors de ce guide : l'installation et l'exploitation du serveur ([installation](installation.md),
[exploitation](exploitation.md)), l'API ([guide de l'API](api.md)), la reprise d'une autre solution
([migration](migration-saas.md)) et le travail quotidien ([réception](utilisateur/reception.md),
[hôte](utilisateur/hote.md), [sécurité](utilisateur/securite.md)).

**Captures.** Elles montrent l'installation de démonstration d'Arc Seuil, avec des données **entièrement fictives**
(« Votre entreprise », « Entité partenaire », personnes et sociétés inventées), sur un écran de 1440 pixels de large,
en thème clair. Les secrets (codes, jetons, phrases Wi-Fi, clés) y sont masqués. Les écrans peuvent différer
légèrement selon la version installée et les connecteurs reliés.

**Une entité, et elle seule.** Tout ce que vous réglez ici concerne **votre entité seulement** : sur un site partagé,
une autre entité garde ses propres réglages, visiteurs et journaux, et vous ne les voyez pas. Si votre compte a un rôle
dans plusieurs entités, changez d'entité par le menu du compte ([Changer d'entité](#changer-dentité)).

**Repères.** Les codes entre parenthèses (`ADM-02`, `SECU-03`…) désignent les exigences d'Arc Seuil ; ils servent à
retrouver les tests (`spec/`) et les décisions (`docs/adr/`) qui s'y rapportent.

## Sommaire

1. [Mise en service pas à pas](#1-mise-en-service-pas-à-pas)
2. [Découvrir le back-office](#2-découvrir-le-back-office)
3. [Écrans d'administration](#3-écrans-dadministration)
4. [Écrans de supervision](#4-écrans-de-supervision)
5. [Écrans du poste vus par l'administrateur](#5-écrans-du-poste-vus-par-ladministrateur)
6. [Annexes](#6-annexes)

## 1. Mise en service pas à pas

Cet ordre évite de revenir en arrière : chaque étape s'appuie sur la précédente (les règlements existent avant que les
types de visiteurs et les sites les choisissent ; les sites existent avant les employés déclarés, le Studio et les
tablettes). Comptez une demi-journée pour un site, hors raccordement des connecteurs par l'exploitant du serveur.

| Étape | Écran | Ce que vous obtenez |
|---|---|---|
| 1 | [Connexion et double authentification](#connexion-et-double-authentification) | votre compte d'administrateur protégé |
| 2 | [Entité](#entité-adm-01) | nom, couleurs, langues, texte de confidentialité, options |
| 3 | [Rôles](#rôles-adm-09), [Annuaire](#annuaire-int-01), [connexion unique](#connexion-unique-microsoft-entra-id-oidc-ou-saml-int-09) | les bonnes personnes avec les bons droits |
| 4 | [Règlements](#règlements-adm-07) | les documents que les visiteurs signent |
| 5 | [Types de visiteurs](#types-de-visiteurs-adm-04-adm-05) | formulaires, envois, consignes, étiquettes |
| 6 | [Sites](#sites-adm-02-adm-03) | bâtiment, entrées, points de rassemblement, réglages du site, règlements présentés |
| 7 | [Employés déclarés](#employés-déclarés-v2-1) | la liste d'urgence complète dès le premier jour |
| 8 | [Studio de la tablette](#studio-de-la-tablette) | parcours, accueil et textes de la tablette, publiés |
| 9 | [E-mails](#textes-des-e-mails-adm-13) | invitations et avis à votre ton |
| 10 | [Conservation des données](#conservation-des-données-adm-12-rgpd-01-rgpd-02) | durées validées par la direction et les RH |
| 11 | [Kiosques](#kiosques-adm-11) | tablettes activées sur leur entrée |
| 12 | [Intégrations](#intégrations-int-01-à-int-07), [Webhooks](#webhooks-int-08), [Jetons d'API](#jetons-dapi) | état des connecteurs, outils reliés |
| 13 | [Contrôle final](#13-contrôle-final) | un parcours d'essai de bout en bout |

### 1. Se connecter et protéger son compte

1. Ouvrez l'adresse de votre Arc Seuil suivie de `/app` et connectez-vous avec votre identifiant de l'annuaire (ou le
   compte de secours créé à l'installation, ou la connexion unique de votre fournisseur d'identité si elle est déjà
   réglée).
2. Si la double authentification est exigée, enrôlez votre application d'authentification (voir
   [Connexion et double authentification](#connexion-et-double-authentification)) et **rangez les dix codes de
   secours** hors de l'ordinateur.
3. Vérifiez en haut à droite le nom de l'entité : c'est celle que vous allez régler.

### 2. Régler l'entité

1. Menu **Administration › Entité**.
2. Nom affiché, couleurs (le contraste est vérifié en direct), langues proposées et langue par défaut, texte de
   confidentialité dans chaque langue.
3. Décidez des options : photo au kiosque, pointage des employés, liens vers l'extérieur, badges des visiteurs, double
   authentification obligatoire.
4. **Enregistrer**. Vérifiez : le message « Modifications enregistrées. » s'affiche à côté du bouton.

### 3. Donner les droits

1. **Administration › Rôles** : attribuez les rôles intégrés aux **groupes de l'annuaire** (plus simple à tenir qu'une
   attribution par personne) ; créez un rôle personnalisé seulement si un besoin n'entre dans aucun rôle intégré.
2. **Administration › Annuaire** : lancez **Synchroniser maintenant** et attendez « Synchronisation terminée. ».
3. Si vos collaborateurs se connectent avec Microsoft Entra ID ou un autre fournisseur : réglez la connexion unique en
   bas de l'écran Rôles.
4. Vérifiez : nommez **au moins deux administrateurs** (le second reçoit les alertes de sécurité et vous remplace).

### 4. Rédiger les règlements

**Administration › Règlements** : un règlement par type (sécurité, confidentialité, règlement interne), titre et texte
dans chaque langue, case **Actif**. Un document existant se reprend d'un fichier Markdown ou d'un PDF. Les types de
visiteurs, les sites et le Studio choisissent ensuite parmi ces règlements.

### 5. Préparer les types de visiteurs

**Administration › Types de visiteurs** : pour chaque type (visiteur, intervenant, livreur…), réglez le formulaire,
les envois, les consignes de sécurité, la liste de tâches, l'étiquette et, si besoin, l'approbation par un responsable.
Le parcours à la tablette se règle à l'étape 8, dans le Studio.

### 6. Régler chaque site

1. **Administration › Sites**, puis **Nouveau site** ou un site existant.
2. Bâtiment (nom, adresse, fuseau horaire, départ automatique), points de rassemblement, entrées, plans d'accès et de
   parking.
3. Réglages de l'entité sur ce site : rappel de la veille, alerte de dépassement, colis, présence des employés, partages.
4. Wi-Fi invité, contrôle d'accès, format d'étiquette, hôtes disponibles, **règlements présentés au kiosque** (ceux de
   l'étape 4), thème du kiosque.
5. **Enregistrer** ; pour un deuxième site semblable, utilisez **Copier vers un autre site**.

### 7. Déclarer les employés

**Administration › Employés déclarés** : déclarez à la main ou importez la liste (CSV ou Excel : Prénom, Nom, Service)
de chaque site. Ces personnes figurent sur la liste d'urgence sans rien faire d'autre.

### 8. Composer la tablette dans le Studio

**Administration › Studio de la tablette** : parcours de chaque type de visiteur (dont les documents à signer, parmi
les règlements de l'étape 4), disposition de l'accueil, textes lus par le visiteur. Essayez sur la tablette simulée,
corrigez ce que les garde-fous signalent, puis **Publier…**.

### 9. Personnaliser les e-mails

**Administration › E-mails** : objet et corps de chaque e-mail, par langue, avec l'aperçu rendu par le serveur.
Laissez le texte par défaut si vous n'avez pas de besoin particulier.

### 10. Fixer la conservation des données

**Administration › Conservation des données** : faites valider les durées par la direction et les RH avant la mise en
service, puis enregistrez-les.

### 11. Activer les tablettes

1. **Accueil**, bloc **Kiosques** : **Nom de la tablette**, **Site**, **Imprimante d'étiquettes** (facultatif), puis
   **Enregistrer la tablette**.
2. Dans la liste, rattachez la tablette à son **Entrée** si le site en a plusieurs.
3. **Générer un code** et saisissez-le sur l'iPad préparé ([tablettes du kiosque](installation.md#tablettes-du-kiosque)).
4. Vérifiez : le statut passe à « en ligne ».

### 12. Vérifier les connecteurs

**Administration › Intégrations** : chaque domaine doit afficher le mode attendu (système réel, simulation, contrat non
vérifié…). Ajoutez les **Webhooks** et les **Jetons d'API** des outils de l'entreprise qui en ont besoin.

### 13. Contrôle final

1. Depuis un type de visiteur, **Prévisualiser au kiosque** : le parcours s'ouvre tel qu'un visiteur le verra, sans rien
   enregistrer ni envoyer.
2. Créez une visite d'essai pour vous-même (**Nouvelle visite**), recevez l'invitation et présentez son QR code à la
   tablette.
3. **Pendant la visite**, ouvrez **Urgence** (liste d'urgence) : vous y figurez, les employés déclarés du site aussi.
4. Pointez le départ, puis vérifiez dans **Urgence** que vous n'y figurez plus.
5. Ouvrez le **Journal** : chaque étape y est tracée. **Vérifier l'intégrité** doit répondre « Journal intact ».

## 2. Découvrir le back-office

![Accueil du back-office d'un administrateur, menu de gauche ouvert](images/administration/01-accueil.png)

**Menu.** À gauche, en trois groupes, seulement les écrans que votre rôle peut ouvrir :

| Groupe | Écrans (administrateur) |
|---|---|
| (sans titre) | Accueil, Registre, Sur site, Visites, Colis, Approbations, Carnet d'adresses, Urgence |
| Pilotage | Liste de surveillance, Statistiques, Journal |
| Administration | Entité, Sites, Employés déclarés, Studio de la tablette, Types de visiteurs, Règlements, Intégrations, Webhooks, Jetons d'API, Envois, E-mails, Conservation des données, Demandes des personnes, Rôles, Annuaire |

L'administrateur intégré a toutes les permissions **sauf la lecture du carnet de tous les hôtes**
(`visitors.read_all`, ADR-0024) : il ne lit pas les carnets personnels des hôtes.

**Aide.** Le bouton « ? » en haut de la page explique l'écran ouvert. Sur l'Accueil, l'encadré « Premiers pas dans
Arc Seuil » donne les repères et les tâches de votre rôle ; masqué par « J'ai compris, masquer », il se rouvre par
« Revoir les premiers pas » dans le menu du compte. Le bouton soleil ou lune passe du thème clair au thème sombre.

**Approbations.** Si vous pouvez approuver des visites, la barre du haut affiche le nombre de visites qui vous attendent
(« 1 à approuver ») ; un clic ouvre l'écran **Approbations**.

**Écran non accessible.** Une adresse tapée à la main d'un écran absent de votre menu affiche « non accessible » ; une
fiche qui n'existe pas, ou qui n'appartient pas à votre entité, affiche « introuvable » sans dire laquelle des deux. Le
serveur refuse de toute façon toute action sans la permission.

**Retour d'une action.** Le résultat d'un enregistrement s'affiche à côté du bouton (« Modifications enregistrées. »,
ou le motif d'un refus). Une lecture qui n'aboutit pas affiche « Réponse non reçue » et un bouton **Réessayer**.

### Menu du compte

![Menu du compte : revoir les premiers pas, mes notifications, déconnexion](images/administration/02-menu-compte.png)

En haut à droite, **Mon compte** : **Revoir les premiers pas**, **Changer d'entité** (si votre compte a un rôle dans
plusieurs entités), **Mes notifications**, **Se déconnecter**.

#### Mes notifications

![Préférences : canal des avis d'arrivée et assistant](images/administration/03-preferences.png)

- **Avis d'arrivée de mes visiteurs** : par e-mail, ou par Microsoft Teams si votre entité l'a relié.
- **Mon assistant** : un collègue de l'entité qui reçoit aussi vos avis et prépare ou modifie vos visites (recherche dès
  3 lettres). Vous pouvez le retirer à tout moment ; vous voyez aussi de qui vous êtes l'assistant.
- **Ma présence** : si l'entité a activé le pointage des employés, et le site la présence des employés, vous pointez
  ici votre arrivée et votre départ (voir [Présence des employés](#présence-des-employés-opt-02)).

#### Changer d'entité

Pour un compte qui a un rôle dans plusieurs entités : la liste des entités s'ouvre, choisissez-en une. Le menu, les
données et le journal deviennent ceux de cette entité. Rien n'est jamais mélangé entre deux entités.

### Sur un téléphone

![Back-office sur un téléphone : onglets en bas et bouton « Plus »](images/administration/04-telephone.png)

Sur un écran étroit, les quatre premiers écrans de l'accueil des visiteurs deviennent des onglets en bas de l'écran ;
les autres, dont toute l'administration, sont dans **Plus**. Les réglages restent plus confortables sur un ordinateur.

### Connexion et double authentification

![Page de connexion](images/administration/05-connexion.png)

- **Identifiant** (annuaire et compte de secours) : 1 à 128 caractères, lettres, chiffres, `.`, `_`, `-`, `@` et
  l'apostrophe des noms. Le préfixe de domaine Windows (`DOMAINE\login`) et le `+` ne sont pas acceptés : saisissez le
  login seul (ou l'adresse `login@domaine`). Un identifiant hors de ce format reçoit « identifiants invalides », sans
  appel à l'annuaire.
- **Connexion unique** : si votre entité l'a réglée, saisissez votre adresse e-mail et vous êtes envoyé chez votre
  fournisseur d'identité. Le **compte de secours reste toujours disponible** sur la même page.
- **Double authentification** : quand elle est exigée, après le mot de passe, le code à six chiffres de votre
  application d'authentification.

![Enrôlement de la double authentification (QR code masqué)](images/administration/06-enrolement-2fa.png)

**Enrôlement.** À la première connexion où elle est exigée : scannez le QR code (ou saisissez la clé), tapez un code
juste, puis **notez les dix codes de secours**, affichés une seule fois, chacun valable pour une connexion. Aucune
session n'est ouverte avant le second facteur.

**Échecs répétés** (la réponse reste celle d'un code faux, sans rien révéler) :

- **compte de secours** : 10 échecs de suite (mot de passe ou code) le **verrouillent durablement** ; un administrateur
  le débloque dans [Rôles](#rôles-adm-09) (**Débloquer**), ou l'exploitant depuis le serveur ;
- **compte de l'annuaire** (quand la double authentification est exigée) : 10 codes faux de suite le **suspendent
  temporairement**, pendant la durée de blocage des connexions de l'installation (15 minutes par défaut, réglage
  `login.lock_period_minutes`) ; la suspension se lève seule, ou plus tôt par un administrateur (**Débloquer**). Un
  compte de l'annuaire n'est jamais verrouillé durablement par Arc Seuil : la sécurité doit pouvoir se connecter pendant
  une évacuation. Le mot de passe reste soumis à la politique de l'annuaire ;
- **connexion unique** : le second facteur est celui du fournisseur d'identité, Arc Seuil ne verrouille rien.

## 3. Écrans d'administration

Chaque écran suit le même plan : à quoi il sert, qui y accède, comment s'en servir, ce que chaque réglage change, ce
que le serveur refuse. Sauf mention contraire, ces écrans demandent la permission `settings.manage` (« Paramétrer
sites, kiosques, champs et règlements ») ; chaque enregistrement est inscrit au [Journal](#journal-adm-10-secu-06).

### Entité (ADM-01)

**Menu :** Administration › Entité.

![Entité : nom, couleurs et aperçu du kiosque](images/administration/10-entite.png)

**Pas à pas.**

1. **Nom de l'entité** : affiché au kiosque, sur le lien visiteur, dans les e-mails et le back-office.
2. **Couleurs de l'entité** : couleur principale et couleur d'accent, avec l'aperçu de l'écran de bienvenue du kiosque.
   Elles servent aussi au lien visiteur et à la carte Wallet ; un site peut avoir ses propres couleurs
   ([thème du kiosque](#thème-du-kiosque)). Un contraste trop faible est signalé (« Contraste … : trop faible ») ;
   **Retirer** revient à la couleur du produit.
3. **Langues proposées** (français, allemand, anglais) et **langue par défaut**.
4. **Texte de confidentialité**, dans chaque langue : affiché sur les écrans de saisie du kiosque et du lien visiteur
   (RGPD-03).
5. Options (voir le tableau), puis **Enregistrer**.

![Entité : langues proposées, langue par défaut, texte de confidentialité et options](images/administration/11-entite-options-1.png)

![Entité : liens vers l'extérieur, badges des visiteurs et double authentification](images/administration/11-entite-options-2.png)

| Réglage | Effet | Par défaut |
|---|---|---|
| Publier le nom des visiteurs dans les annonces intranet | le nom figure dans l'annonce de la visite ; le visiteur en est informé dans son invitation | désactivé |
| Photo des visiteurs au kiosque (KIO-11) | l'écran « Photo » du parcours la propose, avec consentement explicite | désactivé |
| Garder l'entreprise dans les heures des intervenants | voir [Statistiques](#statistiques-sta-01-à-sta-06) | désactivé |
| Pointage des employés (« Ma présence ») | les collaborateurs pointent leur présence depuis le back-office (à activer aussi par site) | désactivé |
| Installation interne : aucun lien externe | aucun lien produit par Arc Seuil dans les e-mails ni à la tablette : ni signature à l'avance, ni pass Wallet | désactivé |
| Signature du règlement avant la venue | lien de signature dans l'invitation | selon l'installation |
| Pass Apple / Google Wallet dans l'invitation | sans effet tant qu'aucun pass n'est relié sur l'installation (l'écran le dit) | désactivé |
| Inclure le motif de la visite dans l'invitation | sinon, le motif reste interne | désactivé |
| Badges des visiteurs | **Aucun badge**, **Numéro de badge saisi par l'accueil** (il figure au registre, sur « Sur site » et dans la liste d'urgence) ou **Badge Exos** (émis par le contrôle d'accès relié) | Aucun badge |
| Double authentification obligatoire | voir ci-dessous | désactivé |

**Photo au kiosque.** Le visiteur lit le texte du consentement (votre entité, la durée de conservation de la règle
« Photos »), coche lui-même la case puis prend la photo ; il peut toujours continuer sans photo, et son arrivée n'est
jamais bloquée. La photo est réduite, débarrassée de toute métadonnée, chiffrée, montrée à la seule réception (lien
« Photo » du registre, chaque consultation est journalisée), jamais envoyée par e-mail, et effacée à l'échéance.

**Double authentification obligatoire** (SECU-03, SECU-08). Activée, chaque compte de l'annuaire ayant un rôle dans
l'entité (ou dans une autre entité qui l'exige : la règle la plus stricte l'emporte) saisit, après son mot de passe, le
code à six chiffres de son application d'authentification ; l'enrôlement est imposé à la connexion suivante
([Connexion et double authentification](#connexion-et-double-authentification)). Les comptes de connexion unique (SSO)
gardent la double authentification de leur fournisseur d'identité, sans code Arc Seuil en plus ; le compte de secours a
toujours son TOTP. La tablette, les liens visiteur et l'API (jetons) ne sont pas concernés.

### Sites (ADM-02, ADM-03)

**Menu :** Administration › Sites.

![Liste des sites](images/administration/12-sites.png)

La liste donne le nom, le fuseau horaire et le statut de chaque site (« Site par défaut », « Accueil partagé »).
**Nouveau site** en crée un ; un clic sur un site ouvre sa fiche. Un site partagé est signalé sans nommer les autres
entités. Sur un site partagé, seuls les réglages du **bâtiment** appartiennent à l'entité principale du site (l'écran
le dit : « Ces champs sont gérés par l'entité principale de cet accueil partagé. ») ; vos réglages propres restent
modifiables.

#### Bâtiment, points de rassemblement et entrées

![Fiche d'un site : bâtiment (nom, adresse, fuseau, départ automatique) et points de rassemblement](images/administration/13-site-batiment-1.png)

![Fiche d'un site : points de rassemblement (suite) et entrées du site](images/administration/13-site-batiment-2.png)

![Fiche d'un site : une entrée, son lieu d'attente et la copie de l'avis d'arrivée](images/administration/13-site-batiment-3.png)

![Fiche d'un site : plans d'accès et de parking](images/administration/13-site-batiment-4.png)

- **Bâtiment** : nom du site, adresse, fuseau horaire (toutes les heures sont saisies et affichées dans celui du site),
  **Départ automatique à** : l'heure à laquelle les visiteurs encore enregistrés sont pointés partis (REC-08).
- **Points de rassemblement** (évacuation) : nom affiché et identifiant interne (minuscules, chiffres, « - » ou « _ »,
  jamais montré aux visiteurs). **Ajouter un point de rassemblement**.
- **Entrées du site** (ADM-16) : un bâtiment peut avoir plusieurs entrées (hall, quai des livraisons…), la première étant
  l'entrée par défaut. Chacune a son nom, son **lieu d'attente** (cité dans l'avis à l'hôte à la place de celui du
  site), son identifiant interne (figé une fois l'entrée utilisée) et jusqu'à 5 adresses qui reçoivent une **copie de
  l'avis d'arrivée** (poste de garde). Rattachez chaque tablette à son entrée dans [Kiosques](#kiosques-adm-11) ; le
  passage garde l'entrée où il a été enregistré (poste d'accueil : entrée par défaut). Le registre et la liste d'urgence
  se filtrent par entrée.
- **Plan d'accès** et **Plan de parking** (PDF, PNG ou JPEG) : joints à l'invitation si l'e-mail le prévoit
  ([Textes des e-mails](#textes-des-e-mails-adm-13)).

#### Réglages de l'entité sur ce site

![Réglages de l'entité sur ce site (Wi-Fi, étiquette et contrôle d'accès décrits plus bas, écartés au pointillé)](images/administration/14-site-reglages.png)

| Réglage | Effet | Par défaut |
|---|---|---|
| Site par défaut | site choisi d'office dans les écrans de l'entité (nouvelle visite, colis, aperçu, heure du journal) ; sinon le premier site | — |
| Visiteurs attendus uniquement (KIO-13) | la tablette ne propose plus l'arrivée sans rendez-vous et affiche « Sans rendez-vous ? Adressez-vous à l'accueil. » ; le poste d'accueil enregistre toujours tout visiteur | désactivé |
| Rappel par e-mail la veille (VIS-14) et heure d'envoi | voir ci-dessous | activé, 17 h |
| Alerte à l'hôte si son visiteur n'a pas pointé sa sortie (REC-09) et marge | un e-mail à l'hôte quand son visiteur est toujours enregistré après la fin prévue + la marge, une fois par passage | activé, 30 min |
| Relance d'un colis non retiré (OPT-01) | rappel au destinataire après le dernier avis, 3 fois au plus ; 0 = aucune relance ; de 1 à 168 h | 24 h |
| Adresse de l'accueil | en copie des avis de colis | vide |
| Présence des employés (OPT-02) | voir ci-dessous | désactivé |
| Partager le registre de ce site | avec les autres entités de l'accueil qui le partagent aussi | désactivé |
| Partager notre liste de surveillance | avec les autres entités du site qui la partagent aussi (seule la correspondance est signalée) ; réservé aux comptes qui gèrent aussi la liste de surveillance | désactivé |

**Rappel de la veille** (VIS-14) : envoyé à partir de l'heure réglée (heure du site) aux visiteurs attendus le
lendemain, une fois, dans la langue de leur invitation, y compris pour une visite créée le jour même (à la passe
suivante, toutes les 15 minutes) ; jamais pour une visite annulée. Son texte se personnalise dans
[Textes des e-mails](#textes-des-e-mails-adm-13). Par **SMS** au lieu de l'e-mail pour le visiteur qui l'a lui-même
accepté, par le lien de son invitation ou au kiosque (NOT-07) : texte fixe et minimal (entité, date, heure, site),
300 SMS au plus par jour et par entité, remise suivie dans [Envois](#envois). Le « jour » des plafonds SMS est le jour
UTC du serveur. L'alerte d'évacuation (URG-07) n'entre dans aucun plafond : elle part au plus une fois par personne
présente.

#### Présence des employés (OPT-02)

Sans effet tant que l'entité n'a pas activé « Pointage des employés » ([Entité](#entité-adm-01)). Activée, chaque
collaborateur de l'entité pointe depuis **Mes notifications › Ma présence** ; jamais à la tablette, et sans QR
personnel. Les employés présents figurent sur la liste d'urgence et dans l'appel nominal. C'est une **donnée RH** :
décidez l'activation et la durée de conservation avec les RH. Les pointages ne sont pas inscrits au journal d'audit
(gardé des années) ; seuls les départs refusés le sont, sans nom. Aucun départ n'est accepté pendant une évacuation :
dans le doute, l'employé reste sur la liste d'urgence. Pour que des personnes figurent sur la liste d'urgence **sans**
pointer, déclarez-les dans [Employés déclarés](#employés-déclarés-v2-1).

#### Contrôle d'accès et Wi-Fi invité

![Fiche d'un site : Wi-Fi invité (phrase du jour jamais réaffichée) et format de l'étiquette](images/administration/15-site-wifi-badges.png)

- **Contrôle d'accès** (affiché quand un système de badges est relié) : **Émettre des badges temporaires sur ce site**,
  **Marge après l'heure de fin prévue** (minutes de validité au-delà de la fin de visite), **Profil d'accès du
  bâtiment** (badge manuel). Le profil d'un badge automatique se règle par [type de visiteur](#envois-et-approbation).
- **Wi-Fi invité** (NOT-03) : **Remettre un accès Wi-Fi à l'arrivée** (selon le type de visiteur), **Nom du réseau
  (SSID)** et **Phrase du jour**. La phrase saisie n'est jamais réaffichée (« définie, jamais réaffichée »). Sans
  contrôleur Wi-Fi relié, saisissez chaque jour la nouvelle phrase posée sur le réseau invité : elle ne vaut que pour la
  journée ; tant qu'il n'y en a pas, l'écran le dit et aucun accès n'est remis. **Générer la phrase du jour** en propose
  une, « pas encore active » : posez-la sur le réseau invité, puis **Elle est posée sur le réseau : l'activer**.
- **Format de l'étiquette** : largeur et hauteur du support en millimètres (imprimante du site).

#### Hôtes disponibles, règlements et thème du kiosque

![Fiche d'un site : hôtes disponibles au kiosque, lieu d'attente et consignes affichées au visiteur](images/administration/16-site-hotes-1.png)

![Fiche d'un site : consigne de badge et règlements présentés au kiosque](images/administration/16-site-hotes-2.png)

- **Hôtes disponibles au kiosque** : **Tous les hôtes de l'entité** ou **Seulement les hôtes choisis** (recherche par
  nom), avec pour chacun un **lieu d'attente** ; **Consignes affichées au visiteur** et **Consigne de badge** (affichée
  seulement si le visiteur reçoit un badge ou une étiquette), dans chaque langue.
- **Règlements présentés au kiosque** : les règlements actifs que ce site fait signer.

##### Thème du kiosque

![Fiche d'un site : thème du kiosque avec aperçu, couleur, logos et image de fond](images/administration/17-site-theme-1.png)

![Fiche d'un site : texte d'accueil et texte de fin de parcours](images/administration/17-site-theme-2.png)

Couleurs propres au site (sinon « Couleur de l'entité »), avec le contraste mesuré ; **Logo** (PNG, JPEG ou SVG, 2 Mo),
**Second logo** pour l'autre fond (facultatif : la tablette prend, zone par zone, celui qui se voit le mieux),
**Image de fond** (PNG ou JPEG, 5 Mo), **Texte d'accueil** et **Texte de fin de parcours** par langue. Un logo SVG ne
s'imprime pas sur l'étiquette (le [modèle d'étiquette](#modèle-détiquette-rec-10) nomme les sites concernés). La
disposition de l'accueil et les autres textes de la tablette se règlent dans le
[Studio de la tablette](#studio-de-la-tablette).

#### Copier vers un autre site (ADM-15)

![Copier les réglages d'un site vers un autre : aperçu de ce qui changera](images/administration/18-site-copie.png)

En bas de la fiche : choisissez le **Site de destination** et les groupes de réglages (textes, couleurs, logo et fond,
hôtes, règlements, badges, étiquettes, rappel de la veille et alerte de dépassement…), **Voir ce qui changera**, puis
**Copier**. L'heure du départ automatique, réglage du bâtiment, se copie seulement vers un site dont votre entité gère
le bâtiment (sinon la copie est refusée). Le site par défaut, le partage du registre, la phrase du Wi-Fi et le reste du
bâtiment (adresse, fuseau, plans, communs à toutes les entités du site) ne sont jamais copiés.

**Refus du serveur.** Un champ trop long ou refusé est nommé (« Un champ est à corriger : … ») et rien n'est
enregistré.

### Employés déclarés (V2-1)

**Menu :** Administration › Employés déclarés.

![Employés déclarés d'un site, et import d'une liste](images/administration/19-employes-declares.png)

Chaque personne déclarée sur un site figure **toujours** sur la liste d'urgence, son PDF et l'appel nominal de ce site,
sans aucun pointage ; une personne désactivée n'y figure plus.

1. Choisissez le **Site**.
2. **Déclarer** une personne (nom complet, service), ou **Importer une liste d'employés** : fichier CSV ou Excel
   (colonnes Prénom, Nom, Service ; 500 lignes et 2 Mo au plus ; **Télécharger le modèle**). Un aperçu ligne par ligne
   s'affiche d'abord ; **Déclarer sur le site (n)** confirme.
3. Sur chaque ligne : **Modifier** (nom et service sur la ligne même ; **Enregistrer**, ou Échap pour annuler),
   **Désactiver** / **Remettre sur la liste**, **Retirer** (ses marques d'appel nominal partent avec).

Chaque déclaration, modification, retrait et import est journalisé sans le nom.

### Studio de la tablette

**Menu :** Administration › Studio de la tablette.

![Studio de la tablette : onglets, tablette simulée et état de publication](images/administration/20-studio.png)

Le Studio modifie ce que la tablette affiche, sur une **tablette simulée**, puis le **publie** sur les tablettes du
site. **Enregistrer ne change rien sur les tablettes** : seul **Publier…** le fait, et une tablette n'applique une
publication qu'à l'accueil, au repos, jamais pendant un visiteur (un parcours commencé se termine sur la version où il a
commencé).

**En haut :** l'état du brouillon (« Brouillon modifié — non publié » ou « identique à la version publiée n°… »), la
version publiée, une publication programmée éventuelle, **Détails des tablettes** (version appliquée par chaque
tablette), **Versions et retour arrière**.

**La tablette simulée :** paysage ou portrait, langue, **Voir le brouillon** / **Voir la version publiée**,
**Essayer la tablette** (on y touche comme un visiteur, sans rien enregistrer), plein écran (Échap pour sortir).

#### Onglet Parcours

![Studio › Parcours : ligne du parcours d'un type de visiteur, étapes et garde-fous](images/administration/21-studio-parcours.png)

Le parcours d'un **type de visiteur**, de l'accueil au récapitulatif, dessiné comme une ligne.

1. Choisissez le **Type de visiteur**.
2. Glissez une étape de la liste **Étapes à ajouter** sur un point de la ligne (ou choisissez un point, puis une étape
   et Entrée : elle s'insère après). Étapes : Identité, Hôte, Formulaire (sautée par la tablette si le type n'a aucun
   champ personnalisé), Document à signer, Points de sécurité, Consignes ou vidéo de sécurité, Photo, Récapitulatif.
   Une étape obligatoire ne se retire pas (« chaque chemin doit y passer »).
3. Un **aiguillage** (selon une réponse) ouvre plusieurs voies : choisissez la question ou le fait qui choisit la voie,
   la valeur de chaque voie ; toute autre réponse suit la voie « Sinon ». Le **visiteur suivi** (réponses choisies dans
   l'écran) allume le chemin qu'il prendrait.
4. Cliquez une station pour la régler (par exemple **Documents à signer** : sans choix, tous les documents actifs du
   site), la monter, la descendre ou la retirer.
5. **Garde-fous** : « Tous les chemins sont jouables. », ou la liste des erreurs à corriger. **Tous les chemins
   possibles** donne chaque chemin et sa durée estimée.
6. **Enregistrer le brouillon** (Annuler et Rétablir défont vos gestes avant l'enregistrement). **Versions
   enregistrées** : **Reprendre** une version figée comme brouillon.

**Une réponse déclarée par le visiteur choisit son chemin** (ADM-14) : quiconque choisit la réponse qui évite une étape
l'évite. Ne faites donc jamais dépendre le règlement, la photo ou une consigne de sécurité d'une réponse librement
choisie ; réservez les aiguillages aux étapes réellement facultatives. Le serveur rejoue le parcours : une étape que la
réponse n'autorise pas à éviter reste exigée, et chaque étape évitée reste tracée sur le passage.

**« Je suis déjà venu·e ».** Sur l'accueil de la tablette, un visiteur sans rendez-vous qui est déjà venu se fait
retrouver par son adresse e-mail ; le serveur décide seul si la personne est connue, et la tablette ne dit jamais si
une personne est déjà venue. Reconnu, il voit **sa fiche** : les champs standard que l'entité demande (voir
[champs montrés sur la fiche du « déjà venu »](#champs-du-formulaire)), modifiables ; l'e-mail et le téléphone n'y
paraissent que masqués (« c•••@•••.ch », « •••• 53 »). **La tablette n'écrit jamais la fiche** : la visite porte ce
que le visiteur a déclaré, et ses corrections attendent l'accueil dans le [carnet d'adresses](#carnet-dadresses-vis-10).

#### Onglet Apparence

![Studio › Apparence : site, onglets et publication](images/administration/22-studio-apparence-1.png)

![Studio › Apparence : tablette simulée et gabarit de l'accueil](images/administration/22-studio-apparence-2.png)

![Studio › Apparence : gabarit par orientation (paysage, portrait)](images/administration/22-studio-apparence-3.png)

![Studio › Apparence : blocs de l'accueil](images/administration/22-studio-apparence-4.png)

**Gabarit de l'accueil** pour chaque orientation, puis **Blocs de l'accueil** : faites glisser un bloc sur la tablette
simulée, au doigt ou à la souris, vers une place qui s'allume, ou déplacez-le avec ↑ et ↓ (une zone pleine refuse le
dépôt). **Ajouter un texte** / **Retirer le texte** ; un texte se met en forme (gras, italique, souligné, couleur,
liens ; sur la tablette, un lien s'affiche en texte avec son adresse). Un logo ou un texte peu lisible sur le fond de
sa zone est signalé avec le contraste mesuré. **Enregistrer** garde le brouillon.

#### Onglet Textes

![Studio › Textes : textes de la tablette par langue](images/administration/23-studio-textes.png)

Les textes que le visiteur lit sur la tablette de ce site, dans chaque langue ; chaque saisie se voit aussitôt sur la
tablette simulée. Un texte trop long ou refusé est nommé ; un texte peu lisible sur son fond est signalé.
**Enregistrer** garde le brouillon.

#### Publier, programmer, revenir en arrière

![Studio : publier maintenant ou à une heure choisie](images/administration/24-studio-publier.png)

**Publier…** ouvre le choix : **Créneau proposé** (« Conseillé » : tiré des passages des semaines précédentes et des
visites prévues), **Maintenant**, **Dans 10 min**, **Dans … min**, ou **À une date et une heure** (heure du site). Ce qui empêche la publication est listé
(« Publication impossible tant que ces points ne sont pas corrigés »), ce qui mérite un coup d'œil aussi (« À vérifier
avant de publier »). Une programmation se modifie (**Modifier l'heure**), s'annule (**Annuler la programmation**) ou
part tout de suite ; si le brouillon a changé depuis, l'écran demande laquelle publier. **Versions et retour arrière** :
**Revenir à cette version** republie une version ancienne sous un nouveau numéro.

### Types de visiteurs (ADM-04, ADM-05)

**Menu :** Administration › Types de visiteurs.

![Liste des types de visiteurs](images/administration/25-types.png)

Visiteur, intervenant, groupe, livreur, candidat·e, plus vos propres types. La liste donne pour chacun le parcours au
kiosque et les champs du formulaire. Pour en créer un : nom et identifiant interne (proposé d'après le nom ;
minuscules, chiffres, « _ »), puis **Créer le type**. Un clic ouvre la fiche du type.

**Le parcours** d'un type (écrans, ordre, aiguillages) se règle dans le Studio : bouton **Modifier le parcours dans le
Studio de la tablette** de la fiche.

#### Consignes ou vidéo de sécurité (KIO-12)

![Fiche d'un type : consignes ou vidéo de sécurité](images/administration/26-type-consignes-1.png)

![Fiche d'un type : avant la visite](images/administration/26-type-consignes-2.png)

Montrées par l'écran « Consignes ou vidéo de sécurité » du parcours (l'écran le rappelle et propose **Ajouter l'écran
dans le Studio › Parcours** s'il manque) : un texte par langue et une vidéo MP4 courte (30 Mo au plus, **Envoyer la
vidéo**), **À chaque visite** ou **À la première visite seulement** ; la vidéo se regarde jusqu'au bout avant de
continuer. Pour un visiteur sans rendez-vous, la « première visite » est décidée par le serveur à l'arrivée.

#### Avant la visite (VIS-13)

Le lien envoyé avec l'invitation et le rappel fait répondre au **questionnaire de pré-visite** (les champs
personnalisés du formulaire) et déposer les **documents demandés** (assurance, certificat… PDF, JPEG ou PNG, 5 Mo au
plus par fichier ; **Demander un document**, obligatoire ou non). Les réponses et les documents se voient sur la fiche
de la visite (chaque téléchargement est journalisé) et les réponses sont reprises à l'arrivée au kiosque. Ils sont
effacés avec la visite ou le visiteur.

#### Modèle d'étiquette (REC-10)

![Fiche d'un type : modèle d'étiquette et liste de tâches](images/administration/27-type-etiquette-1.png)

![Fiche d'un type : première tâche de la liste](images/administration/27-type-etiquette-2.png)

![Fiche d'un type : deuxième tâche et ajout d'une tâche](images/administration/27-type-etiquette-3.png)

Choisissez les champs imprimés et leur ordre (**Monter**, **Descendre**) parmi logo du site, entité, nom du visiteur,
entreprise, hôte, date, type de visiteur et photo. Le QR de sortie est toujours imprimé. La photo n'apparaît que si le
visiteur l'a acceptée au kiosque, et le logo seulement s'il est en PNG ou en JPEG (l'éditeur nomme les sites dont le
logo est en SVG). **Aperçu de l'étiquette (PDF)** ouvre le modèle en cours avec un visiteur fictif, au format du
support du site, avant l'enregistrement. Sans modèle, l'étiquette garde la mise en page standard (entité, nom,
entreprise, hôte, date). Au kiosque, l'étiquette ne s'imprime que dans les 10 minutes qui suivent l'arrivée ; ensuite,
la réception la réimprime depuis « Sur site ».

#### Liste de tâches de l'intervenant (VIS-11)

Consignes de sécurité et équipements de protection à confirmer, par lien, au kiosque (écran « Points de sécurité à
confirmer ») ou à l'accueil ; 20 au plus. **Ajouter une tâche** : type (consigne ou équipement de protection) et
texte par langue.

#### Envois et approbation

![Fiche d'un type : envois, approbation, aperçu au kiosque](images/administration/28-type-envois.png)

| Réglage | Effet |
|---|---|
| Envoyer l'accès Wi-Fi | à l'arrivée, si le site a le Wi-Fi invité : par SMS si le visiteur l'a choisi, sinon par e-mail, sinon à l'écran ; jamais pour une visite de groupe |
| Envoyer le règlement | le PDF des règlements à lire est joint à l'invitation (sauf si l'e-mail d'invitation personnalisé le retire) |
| Envoyer la documentation de sécurité | le PDF « Documentation sécurité » du règlement est joint à l'invitation |
| Visite de groupe | le nombre de participants est demandé |
| Approbation par un responsable avant l'envoi de l'invitation (VIS-16) | voir ci-dessous |
| Imprimer l'étiquette à l'arrivée | une étiquette par arrivée, selon le modèle |
| Profil d'accès (badge automatique) | profil remis au système de contrôle d'accès |

**Approbation** (VIS-16) : chaque visite de ce type attend l'approbation avant toute invitation. Approbateurs : le
responsable de l'hôte dans l'annuaire (s'il a un compte dans l'entité) et les rôles qui portent « Approuver les
visites » (`visits.approve`, donné à l'administrateur). Quatre yeux : ni l'hôte ni l'auteur de la demande n'approuvent
jamais la visite, même s'ils détiennent la permission ou deviennent responsables de l'hôte choisi. Une seule décision
compte : si deux approbateurs décident en même temps, le second voit « déjà décidée ». Une visite approuvée dont la date
ou l'hôte change repasse en attente. Chaque approbateur qui a une adresse e-mail est prévenu ; si aucun n'en a, la
visite attend dans l'écran « Approbations », et l'écran le dit : sur la fiche du type, à la nouvelle visite dès que ce
type est choisi, puis à l'enregistrement (« Aucun approbateur n'a pu être prévenu par e-mail »).

**Aperçu au kiosque** (ADM-08) : choisissez le **Site de l'aperçu**, puis **Prévisualiser au kiosque** : le parcours
s'ouvre dans un nouvel onglet (valable 10 minutes) tel qu'un visiteur le verra, sans rien enregistrer ni envoyer.

#### Dupliquer ce type, appliquer un modèle (ADM-15)

![Fiche d'un type : dupliquer, appliquer un modèle](images/administration/29-type-modele-champs-1.png)

![Fiche d'un type : champs du formulaire](images/administration/29-type-modele-champs-2.png)

- **Dupliquer** : nom du nouveau type (FR) et identifiant interne ; le nouveau type reprend parcours, règles, champs,
  tâches, consignes (texte et vidéo), questionnaire de pré-visite avec ses documents demandés, et modèle d'étiquette.
- **Appliquer un modèle à ce type** : choisissez un autre type comme **Modèle**, **Voir ce qui changera**, puis
  **Appliquer le modèle**. Le type garde son identifiant, son nom et ses visites ; il reprend les réglages du modèle
  (parcours, règles, envois, tâches, consignes et vidéo, questionnaire et documents demandés) ; les champs du modèle
  sont ajoutés ou mis à jour, ceux propres au type restent. Si un parcours est en cours d'édition dans le Studio,
  l'écran montre le chemin avant et après et demande **Remplacer**. Les visites déjà annoncées de ce type suivent le
  nouveau parcours dès leur arrivée au kiosque ; les réponses et signatures déjà recueillies sont gardées. Si le modèle
  a un champ de même identifiant mais d'un autre type (liste au lieu de texte…), l'aperçu le nomme et l'application est
  refusée : renommez ou alignez le champ d'abord.

#### Champs du formulaire

Tableau des champs : libellé, type de champ (Texte, Liste, Case à cocher, Date), exigence (Obligatoire, Optionnel,
Masqué). **Modifier le libellé** garde l'identifiant et les valeurs du champ : les réponses déjà saisies restent
lisibles (une liste garde autant de valeurs, dans le même ordre). **Nouveau champ** : libellé par langue, type,
exigence, valeurs d'une liste séparées par des virgules, puis **Ajouter le champ**. Une modification des champs
s'applique tout de suite sur la tablette, sans « Publier ».

**Champs montrés sur la fiche du « déjà venu »** : la tablette montre à une personne déjà venue les champs standard
(civilité, prénom, nom, entreprise, fonction, e-mail, téléphone) **Obligatoires** ou **Optionnels** dans au moins un
type ; un champ **Masqué** partout n'y figure pas et n'est jamais proposé comme correction. Chez une entité neuve,
**Fonction** et **Téléphone** sont masqués. Pour que la fiche montre le téléphone (masqué, « •••• 53 ») : dans la fiche
du type (par exemple « Visiteur »), champ **Téléphone**, exigence **Optionnel**, puis enregistrer ; la tablette le
demande alors aussi aux nouvelles personnes de ce type. Même geste pour **Fonction**. Les captures de ce guide montrent
les deux (fonction pour tous les types, téléphone pour « Visiteur »).

### Règlements (ADM-07)

**Menu :** Administration › Règlements.

![Liste des règlements, versions et signatures](images/administration/30-reglements.png)

Un règlement par type (sécurité, confidentialité, règlement interne) ; la liste donne la version en vigueur, sa date et
son nombre de signatures, et les **versions précédentes**. **Nouveau règlement** ou un clic ouvre la fiche.

![Fiche d'un règlement : type, titre et texte par langue](images/administration/31-reglement-1.png)

![Fiche d'un règlement : reprise d'un fichier Markdown, validité, document de sécurité, comparaison de versions](images/administration/31-reglement-2.png)

![Fiche d'un règlement : aperçu par langue et en PDF](images/administration/31-reglement-3.png)

1. **Titre** et **Texte** dans chaque langue, mis en forme avec le ruban comme dans un traitement de texte.
2. **Validité de la signature (jours)**, case **Actif**, **Documentation sécurité** (PDF, 5 Mo).
3. **Aperçu** : le texte tel que le serveur l'affichera, après assainissement. Puis enregistrez.

**Versions.** Modifier le texte crée la **version suivante**, en vigueur à la prochaine publication : les visiteurs
signent la nouvelle version à leur prochaine venue ; les signatures déjà recueillies restent attachées à leur version.
Une version signée ou publiée sur les tablettes est **figée** (l'écran le dit) : la changer crée la suivante.
**Remettre cette version en vigueur** reprend une version ancienne sous un nouveau numéro. Décocher **Actif** : à la
prochaine publication, plus aucun règlement de ce type n'est en vigueur (l'écran le dit).

![Comparer deux versions d'un règlement](images/administration/32-reglement-comparer.png)

**Comparer avec une autre version** : ajouté souligné, retiré barré, langue par langue, changements de mise en forme
nommés.

**Reprendre un règlement existant.**

- **Depuis un fichier Markdown** : langue du fichier, **Fichier Markdown (.md)** ; relisez le texte, puis enregistrez
  ([migration](migration-saas.md#3-reprendre-les-règlements)).
- **Depuis un PDF** (bouton **Importer un PDF** du ruban de chaque éditeur de texte : règlements, e-mails, champs courts).

![Import d'un PDF : écran de réconciliation](images/administration/33-import-pdf.png)

Le PDF est lu **dans le navigateur** (il n'est jamais envoyé au serveur ; seules ses images le sont, comme par
« Image »), puis un écran de **réconciliation** s'ouvre : à gauche le PDF tel qu'il est imprimé, à droite le texte
repris, déjà modifiable, et au-dessus un **rapport** (part du texte reprise, titres, listes, tableaux et images
retrouvés, en-têtes et pieds de page répétés retirés, mots coupés recollés). Les **zones à vérifier** (tableau sans
traits, texte d'une police illisible, page scannée non reprise) ont un bouton « Voir » qui les encadre dans le PDF et
sélectionne leur texte à droite. Rien ne change dans le champ avant **Remplacer le texte**, **Insérer ici** (à
l'endroit du curseur) ou **Annuler** (Échap). Un champ court ne garde que du texte : le rapport le dit.

Refus, dits en clair : PDF de plus de 10 Mo, de plus de 40 pages, ou dont la lecture dépasse 20 secondes ; PDF
entièrement scanné (pas de reconnaissance de caractères) ; PDF protégé par un mot de passe (en enregistrer une copie
sans mot de passe) ; PDF incomplet ou endommagé ; texte d'une police sans correspondance de caractères. Une image de
plus de 16 millions de pixels n'est pas reprise (le rapport la compte) ; ajoutez-la par « Image » après l'avoir
réduite.

### Intégrations (INT-01 à INT-07)

**Menu :** Administration › Intégrations.

![Intégrations : connecteurs, mode et résilience](images/administration/34-integrations.png)

L'adaptateur de chaque domaine (annuaire, contrôle d'accès, Wi-Fi, impression, SMS, messagerie, intranet, Microsoft
Teams, pass Wallet) et son **mode** : « Système réel configuré », « Système réel, contrat d'interface NON vérifié »,
« Simulation (aucun système réel relié) » (toujours affichée comme telle, jamais comme « connectée »), « Sans système
relié : phrase du jour saisie par l'administrateur », « Non relié : aucun envoi », « Non configuré », « Configuration
invalide ». La passerelle SMS (INT-12) reste « contrat NON vérifié » tant que le fournisseur choisi
n'a pas été contrôlé, Teams (INT-10) tant que le flux du client ne l'a pas été sur un tenant de test. Le raccordement
se configure sur le serveur ([installation](installation.md#configuration-env)) ; cet écran le montre, il ne le règle
pas.

**Mode dégradé** (panne d'un service extérieur) : badges en échec depuis 24 h, comptes de secours avec TOTP pouvant
lancer l'évacuation (à défaut, l'écran le signale : si l'annuaire tombe, personne ne pourrait se connecter), transport
d'e-mails de secours, refus du relais d'e-mails, date de la copie locale de l'annuaire.

**SMS d'évacuation et passerelle de la plateforme** (URG-07) : en évacuation RÉELLE, même une entité réglée « SMS :
aucun » ou sans passerelle reliée voit les numéros de ses visiteurs présents partir par le fournisseur SMS de la
plateforme, si celle-ci en a un réel (intérêt vital) ; seule l'alerte d'évacuation emprunte ce repli, jamais un rappel
ni un accès Wi-Fi. Le journal le note (compte « platform_fallback »). Un exercice n'envoie rien sans choix explicite,
et alors aux seuls visiteurs qui ont choisi le SMS.

**Teams et protection des données** (INT-10) : l'avis Teams fait passer le nom et l'entreprise du visiteur, le site,
l'heure et le lieu d'attente par Microsoft (Power Automate, puis Teams), un sous-traitant de plus que l'e-mail.
Inscrivez Microsoft au registre des sous-traitants de l'entité et informez les visiteurs avant de relier Teams ; seuls
les collaborateurs encore membres de l'entité reçoivent l'avis (contrôlé au moment de l'envoi).

**Installation de démonstration seulement** : deux blocs, **Panne simulée** (coupe en apparence une intégration de
votre entité pour montrer la file de reprise ; rien de réel n'est coupé ; **Rétablir et reprendre maintenant**) et
**Invitation Outlook simulée** (une invitation de réunion arrive dans Visites comme si elle venait de la boîte dédiée).
Ils n'existent pas sur une installation de production.

### Webhooks (INT-08)

**Menu :** Administration › Webhooks.

![Webhooks : point de terminaison, vérification de la signature (valeur de la signature masquée), livraisons](images/administration/35-webhooks.png)

Arc Seuil prévient vos applications à chaque événement choisi (visite créée, modifiée ou annulée, arrivée, départ) par
un POST JSON signé (HMAC-SHA256).

1. **Nouveau webhook** : URL (HTTPS) et événements, puis **Ajouter**.
2. **Copiez le secret aussitôt** : il ne s'affiche qu'une fois. **Nouveau secret** en crée un autre (l'ancien ne vaut
   plus).
3. **Vérifier la signature** : un envoi d'essai « ping », sans donnée, calculé sur place (rien ne part sur le réseau) ;
   l'écran montre la cible signée, les en-têtes et le corps brut, pour comparer avec le calcul de votre récepteur.
4. **Mettre en pause** / **Réactiver**, **Retirer** (l'historique des livraisons est effacé).

**Dernières livraisons** : l'événement, son résultat et le nombre de tentatives. Le détail technique est dans le
[guide de l'API](api.md).

### Jetons d'API

**Menu :** Administration › Jetons d'API.

![Jetons d'API : liste et création (jeton masqué)](images/administration/36-jetons-api.png)

Un jeton permet à un outil de l'entreprise (intranet, tableau de bord) de lire Arc Seuil par l'API publique, pour cette
entité seulement.

1. **Nom de l'outil**, **Expire le** (ou sans expiration), puis **Créer le jeton**.
2. Le jeton s'affiche **une seule fois** : **Copier**, rangez-le dans le coffre de l'outil appelant, puis **J'ai rangé
   le jeton**.
3. La liste donne la dernière utilisation de chaque jeton. **Révoquer** coupe l'accès de l'outil immédiatement.

Voir le [guide de l'API](api.md).

### Envois

**Menu :** Administration › Envois.

![Envois : état de chaque e-mail et SMS, sans contenu](images/administration/37-envois.png)

L'état de chaque e-mail et SMS envoyé par Arc Seuil (en file, envoyé, échec et son motif, non remis pour quota du jour),
avec la date, le modèle, le canal, le destinataire masqué et le nombre de tentatives, **sans le contenu**. Filtre par
statut ; pages précédente et suivante. Un échec dit sa cause : serveur de messagerie qui n'a pas répondu (nouvel essai
automatique), envoi refusé (vérifier les réglages de messagerie avec l'exploitant).

Sur l'installation de démonstration seulement, **Voir l'e-mail** et **Voir le SMS** montrent le message tel que reçu.

### Textes des e-mails (ADM-13)

**Menu :** Administration › E-mails.

![E-mails : liste des e-mails par groupe et éditeur de l'objet et du corps](images/administration/38-emails.png)

Les e-mails envoyés par Arc Seuil, rangés par groupe, à rédiger comme dans un traitement de texte.

1. Choisissez un e-mail dans la liste (« personnalisé » marque ceux que vous avez changés), puis la **Langue**.
2. **Objet** (vide : l'objet par défaut, affiché sous le champ, est envoyé) et **Corps de l'e-mail** : texte libre,
   données insérées par le menu **Données** (liste blanche de variables) et blocs gris obligatoires de cet e-mail (QR
   code, date, lieu, liens), qui ne s'effacent pas.
3. Pièces jointes de l'invitation : **Joindre les plans d'accès et de parking du site**, **Joindre les règlements à lire
   (PDF)**.
4. **Aperçu** : l'e-mail rendu par le serveur, avec vos textes autour du contenu fixe.
5. **Enregistrer** ; **Revenir à l'e-mail par défaut** retire votre texte dans cette langue.

![Aperçu d'un e-mail rendu par le serveur : rendez-vous et QR code d'arrivée (masqué)](images/administration/39-email-apercu-1.png)

![Aperçu d'un e-mail rendu par le serveur : liens du visiteur](images/administration/39-email-apercu-2.png)

Valable pour les prochains envois ; les e-mails déjà partis ne changent pas. Un e-mail ne contient jamais de photo ni
de détail d'un règlement signé (NOT-04).

### Conservation des données (ADM-12, RGPD-01, RGPD-02)

**Menu :** Administration › Conservation des données.

![Conservation des données : durées, aperçu de la prochaine purge](images/administration/40-conservation.png)

Une durée par type de donnée, dans des bornes fixes, à **faire valider par la direction et les RH** avant la mise en
service. La purge tourne chaque nuit et est journalisée ; **Prochaine purge** montre ce qu'elle supprimera
ou anonymisera ; **Purger maintenant** la lance en tâche de fond, après confirmation, sans retour possible (l'écran
suit son avancement et dit si le traitement en arrière-plan semble arrêté).

| Type | Par défaut | Bornes |
|---|---|---|
| Visites | 365 jours | 30 à 3 650 |
| Photos | 30 jours | 1 à 365 |
| Signatures | 3 ans | 1 à 10 ans |
| Liste de surveillance (revue) | 365 jours | 30 à 730 |
| Journal d'audit | 5 ans | 1 à 10 ans |
| Colis remis ou rendus (OPT-01) ; colis jamais retiré, tenu pour abandonné | 90 jours après la remise ; 90 jours après la réception | 7 à 730 |
| Présence des employés (OPT-02) | fin de la journée + 1 jour (à valider avec les RH) | 1 à 31 |

Les livraisons de webhook de plus de 30 jours sont aussi purgées. Les signatures et le journal d'audit sont des tables
**en ajout seul** : cette version conserve leurs lignes sans les purger, quelle que soit la durée réglée
([ADR-0025](adr/0025-purge-des-tables-en-ajout-seul.md)) ; tenez-en compte dans votre registre des traitements.
**L'image d'une signature manuscrite, elle, est effacée avec les autres données du visiteur** : quand
la purge anonymise un passage échu ou un visiteur sans visite récente, et quand une personne demande l'effacement de ses
données. Il reste la preuve de signature, sans donnée personnelle : date, version du règlement et empreinte du texte
signé ; le visiteur lié est anonymisé. Les statistiques sont des agrégats sans donnée personnelle et survivent à la
purge (STA-01).

### Demandes des personnes (RGPD-04)

**Menu :** Administration › Demandes des personnes (permission `privacy.manage`).

![Demandes des personnes : recherche, export et effacement](images/administration/41-demandes-personnes.png)

Droit d'accès et d'effacement d'un visiteur, pour cette entité seulement.

1. Recherchez la personne par son nom, son nom complet ou son entreprise, **en entier**, puis **Rechercher**.
2. **Exporter ses données (JSON)** (le fichier qui fait foi), **Exporter en PDF** (le même contenu, lisible) ou **Tout
   exporter avec les documents (ZIP)** : le JSON, le PDF et les documents qu'elle a déposés par le questionnaire de
   pré-visite, nommés par date et demande, jamais par leur nom d'origine ; l'archive est produite à la volée, sans
   fichier en clair sur le serveur.
3. **Effacer** : tapez le mot `EFFACER` pour confirmer (le même mot en français, en allemand et en anglais) ; tout est
   effacé en une opération.

Une personne qui a signé un règlement est anonymisée plutôt que supprimée (la preuve de signature reste) ; l'image de
chacune de ses signatures est effacée. Chaque recherche, export (avec son format et, pour l'archive, le nombre de
documents) et effacement est journalisé.

### Rôles (ADM-09)

**Menu :** Administration › Rôles (permission `roles.manage`).

![Rôles : rôles de l'entité et leurs permissions](images/administration/42-roles-1.png)

![Rôles : formulaire de rôle personnalisé](images/administration/42-roles-2.png)

Quatre rôles intégrés, non modifiables :

| Rôle | Pour qui | Peut notamment |
|---|---|---|
| Administrateur | administration de l'entité | tout, sauf lire les carnets personnels des hôtes (ADR-0024) |
| Réceptionniste | accueil | préparer toute visite, registre, arrivées et départs, badges, présence, évacuation, carnet en lecture |
| Sécurité | sécurité, sûreté | liste de surveillance, évacuation, présence, liste d'urgence ; ses propres actions au journal |
| Hôte | tout collaborateur | préparer ses visites, voir ses visiteurs sur site |

Le détail permission par permission est en [annexe](#permissions-des-rôles-intégrés).

**Rôles de l'entité** : nom, permissions, nombre de comptes ; un rôle sans aucun membre joignable par e-mail est signalé
(les demandes d'approbation ne lui seraient annoncées qu'à l'écran). **Nouveau rôle personnalisé** : nom, identifiant
interne, permissions cochées, **seulement parmi celles que vous détenez**.

![Rôles : attributions des comptes](images/administration/43-roles-attributions-1.png)

![Rôles : groupes de l'annuaire](images/administration/43-roles-attributions-2.png)

- **Attributions** : identifiant de l'annuaire, rôle, **Attribuer**. La liste montre l'origine de chaque attribution
  (à la main, « par groupe AD », « par groupe de la connexion unique ») et l'état du compte (désactivé ; « compte verrouillé (10 échecs) » : compte
  de secours verrouillé, ou compte de l'annuaire suspendu pour un temps, voir
  [Connexion et double authentification](#connexion-et-double-authentification)). Actions : **Débloquer** (lève le
  verrou ou la suspension), **Réinitialiser la double authentification** (ses sessions
  sont fermées ; il ou elle s'enrôle à nouveau), retirer le rôle.
- **Groupes de l'annuaire** : nom distinctif du groupe (DN) → rôle. Les membres du groupe reçoivent le rôle à leur
  prochaine connexion ou à la synchronisation horaire ; retirer la correspondance retire le rôle.

**Refus du serveur** : modifier un rôle intégré ; accorder une permission que vous n'avez pas ; modifier vos propres
rôles (« demandez à un autre administrateur ») ; retirer à la main un rôle venu d'un groupe de l'annuaire ; retirer le
dernier administrateur actif (« l'entité doit garder au moins un administrateur actif »). Tout changement de rôle est
journalisé et les sessions concernées sont revérifiées.

#### Connexion unique Microsoft Entra ID, OIDC ou SAML (INT-09)

![Rôles : connexion unique, adresse de retour et fournisseur d'identité](images/administration/44-sso.png)

En bas de l'écran Rôles. Les collaborateurs se connectent avec leur compte Microsoft (ou d'un autre fournisseur OpenID
Connect : Keycloak, ADFS 2019, Okta…), à côté de l'annuaire LDAP ; le **compte de secours reste toujours disponible**.
Modifier le fournisseur exige **toutes** les permissions de l'entité (il peut ouvrir n'importe quel rôle) ; sinon
l'écran est en lecture seule.

1. Chez Microsoft Entra : inscrire une application web, **adresse de retour** = celle affichée par l'écran
   (`https://<votre-seuil>/app/sso/callback`), créer un secret, et dans « Configuration du jeton » ajouter la
   revendication **groups** (de préférence « groupes attribués à l'application », pour rester sous la limite de
   200 groupes).
2. Dans Arc Seuil : protocole OIDC, **Émetteur** `https://login.microsoftonline.com/<identifiant du locataire>/v2.0`,
   **Identifiant de l'application (client)**, **Secret de l'application** (écriture seule : jamais réaffiché ni
   journalisé), **Revendication des groupes**, puis **Activer la connexion unique**.
3. **Domaines de connexion** : ajoutez chaque domaine des adresses (ex. `acme.example`), publiez l'enregistrement
   DNS TXT indiqué (`_arc-seuil.<domaine>`), puis **Vérifier** (« prouvé le … »). Un domaine n'est pris en compte
   qu'une fois prouvé, et ne peut appartenir qu'à une seule entité de l'installation. Sans DNS public (intranet),
   l'opérateur du serveur le prouve : `bin/rails "seuil:sso:verify_domain[<slug de l'entité>,<domaine>]"` (le domaine
   doit avoir été ajouté dans l'écran).
4. **Groupes → rôles** : dans « Groupes de l'annuaire », ajouter `oidc:<identifiant d'objet du groupe Entra>` → rôle
   (`saml:<valeur du groupe>` pour un fournisseur SAML).

L'écran montre aussi l'état (activée, désactivée, fournisseur injoignable), la **dernière lecture des clés** (**Relire
les clés**) et **Retirer le fournisseur** (les comptes qui s'y connectaient sont déconnectés). Si l'adresse publique de
l'application n'est pas configurée, l'écran le dit et la connexion unique reste fermée : les adresses de retour, de
réponse et l'identifiant SAML viennent de `SEUIL_APP_URL` (sinon `https://SEUIL_HOST`), jamais de l'adresse tapée dans
le navigateur.

**SAML 2.0** (OIDC reste recommandé) : choisir le protocole SAML ; chez Microsoft Entra (application d'entreprise,
« Authentification unique » SAML), déclarer l'**identifiant** et l'**adresse de réponse (ACS)** affichés par l'écran,
choisir un identifiant d'utilisateur **persistant** ou adresse (un NameID « transitoire » est refusé), ajouter la
revendication de groupes ; dans Arc Seuil, coller l'**identifiant du fournisseur**, l'**adresse de connexion** et le
**certificat de signature** (PEM ; « inchangé si vide »), l'attribut du login et celui des groupes. Arc Seuil exige une
assertion **signée** par ce certificat (RSA ≥ 2048 bits, en cours de validité), destinée à cette entité, dans son délai,
et répondant à une demande partie d'Arc Seuil (pas de connexion lancée depuis le portail Microsoft). Le certificat
expire : en poser le successeur avant l'échéance affichée.

**Règles.** Un compte est créé à la première connexion (source « sso ») ; il n'est **jamais rattaché** à un compte de
l'annuaire ou de secours qui porterait le même login (refus « ce login existe déjà ») ; les rôles suivent les groupes du
jeton à chaque connexion, dans cette entité seulement ; sans rôle, la connexion est refusée. **Une adresse = une
entité** : un domaine n'appartient qu'à une entité de l'installation, et un login n'existe qu'une fois ; un collaborateur
ne peut donc être servi en SSO que par une seule entité (pour un groupe de sociétés sur une même installation,
l'annuaire LDAP reste le chemin des comptes multi-entités).

**Limite connue (SECU-10)** : qui règle le fournisseur d'identité choisit aussi qui Microsoft
(ou le fournisseur SAML) authentifie. Un administrateur pourrait donc, en théorie, faire émettre un jeton au login
d'une réceptionniste et lire ainsi les carnets d'adresses, ce que ses propres permissions lui refusent
(`visitors.read_all`, ADR-0024). Ce détour est fermé en pratique par la preuve du domaine (DNS ou opérateur) et par la
règle « jamais rattaché à un compte existant », et il est détecté : **chaque** réglage ou
retrait du fournisseur, et chaque ajout, preuve ou retrait de domaine, est journalisé (`sso.*`) et annoncé par e-mail à
**tous les autres administrateurs actifs** de l'entité (nature du changement, domaine, heure ; l'auteur se lit dans le
journal d'audit). Une preuve d'opérateur prévient tous les administrateurs. Dans une entité à un seul administrateur,
l'alerte part à lui seul et le lui rappelle. **Recommandation** : nommez au moins deux administrateurs, et confiez le
réglage de la connexion unique à une procédure à deux personnes ; Arc Seuil ne demande pas de seconde confirmation dans
l'application. Une session ouverte dure 12 h au plus et n'est pas revérifiée chez Microsoft : un compte désactivé chez Microsoft ne
peut plus se reconnecter, mais sa session en cours se ferme à son échéance, ou tout de suite en désactivant le compte
dans Arc Seuil.

**Départs (déprovisionnement)** : Microsoft ne prévient pas Arc Seuil du départ d'un collaborateur. Un compte SSO qui
ne s'est pas connecté depuis **30 jours** (réglage `SEUIL_SSO_ROLE_MAX_IDLE_DAYS`, de 7 à 365 ; hors bornes : 30 et
avertissement au démarrage) perd chaque nuit les rôles venus de ses
groupes et ses sessions sont fermées ; il les retrouve à sa prochaine connexion si Microsoft l'accepte encore. Les rôles
attribués à la main restent : à retirer par l'administrateur au départ. L'entité ne perd jamais son dernier
administrateur actif par cette règle (journalisé). Pour un départ immédiat : désactiver le compte dans Microsoft **et**
dans Arc Seuil.

**Domaines** : un domaine prouvé par DNS est relu chaque nuit ; si l'enregistrement TXT manque depuis **7 jours**
(`SEUIL_SSO_DOMAIN_GRACE_DAYS`, de 1 à 60 ; hors bornes : 7 et avertissement au démarrage), il redevient « à
prouver » (un domaine expiré puis racheté ne garde pas sa preuve). Garder l'enregistrement TXT publié.

**Découverte des domaines (limite connue)** : la page de connexion répond « aucune connexion unique pour cette
adresse » ou part vers le fournisseur : on peut donc savoir qu'un domaine utilise Arc Seuil, comme on le sait déjà de
Microsoft par sa propre découverte de domaine. Aucune donnée de l'entité n'est révélée ; le message reste clair pour
les collaborateurs. Si le nom de votre domaine est lui-même confidentiel, n'activez pas la connexion unique pour ce
domaine.

**Microsoft en panne** : la page de connexion dit « Microsoft ne répond pas : utilisez le compte de secours » ; après
3 échecs en 30 s, plus aucun appel n'est tenté pendant 30 s (coupe-circuit). Les clés de signature sont gardées en base
et relues toutes les 6 heures ; la dernière version valable sert pendant une panne. L'arrivée des visiteurs et la liste
d'urgence ne dépendent jamais du fournisseur.

### Annuaire (INT-01)

**Menu :** Administration › Annuaire (permission `roles.manage`).

![Annuaire : dernière synchronisation et synchronisation manuelle](images/administration/45-annuaire.png)

Les comptes sont synchronisés avec l'annuaire de l'entreprise toutes les heures (noms, e-mails, services, responsables,
rôles par groupe). Un compte désactivé dans l'annuaire est désactivé ici et ses sessions sont fermées.
**Synchroniser maintenant** lance une passe (une nouvelle demande n'est possible qu'après un court délai, que l'écran
indique). Si une passe devait désactiver plus de 20 % des comptes, elle s'arrête : vérifiez l'annuaire, puis
**Forcer la synchronisation**. Le compte de secours, sans annuaire, se crée sur le serveur
([installation](installation.md#compte-de-secours-sans-annuaire)).

### Kiosques (ADM-11)

**Où :** sur l'**Accueil**, bloc **Kiosques** (permission `settings.manage`).

![Kiosques : tablettes, statut, entrée et code d'activation (masqué)](images/administration/46-kiosques.png)

1. **Nom de la tablette**, **Site**, **Imprimante d'étiquettes** (facultatif), puis **Enregistrer la tablette**.
2. **Générer un code** : code d'activation à usage unique, valable jusqu'à l'heure affichée ; un nouveau code remplace
   le précédent. Saisissez-le sur l'iPad préparé ([tablettes du kiosque](installation.md#tablettes-du-kiosque)).
3. Rattachez la tablette à son **Entrée** ([entrées du site](#bâtiment-points-de-rassemblement-et-entrées)).
4. Suivez son **Statut** : en attente d'activation, en ligne, hors ligne depuis…, révoqué. **Renommer** ; **Révoquer**
   en cas de perte (la tablette devra être réactivée par un nouveau code). Révoquer l'appareil que vous utilisez fait
   quitter le mode borne à cette tablette : l'écran le demande explicitement.

## 4. Écrans de supervision

Menu **Pilotage**. Ces écrans ne règlent rien : ils montrent ce qui se passe, et l'administrateur y garde la main sur
la liste de surveillance.

### Liste de surveillance (SEC-01 à SEC-04)

**Menu :** Pilotage › Liste de surveillance (permission `watchlist.manage` : administrateur et sécurité seulement).

![Liste de surveillance : entrées, revue annuelle, alertes en direct](images/administration/50-liste-surveillance.png)

Les personnes **interdites** d'accès et les **VIP** de l'entité. Ces données sont chiffrées ; chaque consultation est
journalisée ; il n'existe aucun export.

1. **Nouvelle entrée** : prénom, nom (obligatoire), entreprise (conseillés : ils servent au rapprochement), type
   (interdit ou VIP), motif, puis **Enregistrer**.
2. **Rechercher** dans la liste ; **Modifier**, **Retirer**.
3. **Revue annuelle** : une entrée non revue depuis un an est signalée (« à revoir ») ; **Confirmer après revue**, la
   modifier ou la supprimer. La durée de revue se règle dans [Conservation des données](#conservation-des-données-adm-12-rgpd-01-rgpd-02).

Arc Seuil compare chaque visiteur à la liste à la pré-annonce et à l'arrivée ; le visiteur ne voit jamais rien ; une
alerte s'affiche ici en direct et part par un e-mail **sans nom** aux comptes qui gèrent la liste.

**« Nom impossible à comparer à la liste : vérifiez la personne vous-même ».** Un nom qui ne peut pas être comparé (par
exemple sans aucune lettre exploitable) ne passe jamais pour « aucune correspondance » : Arc Seuil lève cette alerte,
par le même chemin qu'une correspondance (écran et e-mail sans nom), à la pré-annonce comme à l'arrivée. **À
l'arrivée**, le contrôle est tenu pour échoué : le badge automatique et l'accès Wi-Fi sont **retenus** jusqu'à la
décision de la sécurité, comme pour une personne interdite ; l'arrivée elle-même est enregistrée. Vérifiez alors
l'identité de la personne sur place : **Lever (fausse alerte)** remet le badge et l'accès Wi-Fi si la personne est
encore sur site ; **Confirmer** les laisse retenus (la réception peut toujours émettre un badge à la main, journalisé).

Le partage d'une liste entre entités d'un même site se décide dans la fiche du site. Seuils de rapprochement, décisions sur une alerte
et liste partagée : voir le [guide de la sécurité](utilisateur/securite.md#la-liste-de-surveillance-sec-01-sec-03).

### Statistiques (STA-01 à STA-06)

**Menu :** Pilotage › Statistiques (permission `stats.read`).

![Statistiques : période, chiffres de la période, visites par jour, arrivées par heure](images/administration/51-statistiques-1.png)

![Statistiques : arrivées par heure, par entité, par type de visiteur, par site et par hôte](images/administration/51-statistiques-2.png)

1. Choisissez la **Période** (ou **Du** / **Au**) et le **Site** (ou **Tous**), puis **Filtrer**.
2. Lisez les chiffres : visites, arrivées (une visite de groupe compte une arrivée par personne), absents, taux de
   pré-annonce, taux de signature du règlement, heure de pointe, durée moyenne des visites ; les graphiques **Visites
   par jour** et **Arrivées par heure** (barres et tableau) ; la ventilation **Par entité** sur un site partagé.
3. **Exporter en CSV** : les agrégats, sans aucune donnée personnelle.

**Affluence (STA-04)** : arrivées par heure du site, heure de pointe et durée moyenne des visites terminées (départ
pointé moins arrivée ; une visite partie sans pointer, ou close par le départ automatique, compte dans l'affluence, pas
dans la durée). Une visite à cheval sur minuit compte au jour et à l'heure de son arrivée. Ces chiffres sont gardés
dans les agrégats du jour, sans donnée personnelle ; les jours agrégés avant cette mesure reprennent leurs heures tant
que les passages sont conservés, sinon l'écran dit la part des arrivées dont l'heure est connue.

![Statistiques : heures des intervenants par entreprise](images/administration/52-statistiques-intervenants-1.png)

![Statistiques : exports programmés](images/administration/52-statistiques-intervenants-2.png)

**Heures des intervenants (STA-05)** : pour les types « intervenant » (clé ou profil d'accès `contractor`), heures
cumulées par entreprise, nombre de passages, de personnes et de jours ; les présences encore en cours ou closes par le
départ automatique sont comptées à part (« Sans départ pointé »), sans heures. **Exporter les heures en CSV** :
entreprise × jour, sans nom de personne, journalisé. Ces heures sont agrégées chaque nuit et avant chaque purge par jour,
site et type, sans nom de personne : elles survivent à l'effacement des visites (RGPD-02). « Personnes-jours »
additionne les personnes distinctes de chaque jour. Un type renommé dont ni la clé ni le profil d'accès ne valent
`contractor` sort de ces chiffres.

> **Entreprise dans l'agrégat** (réglage « Garder l'entreprise dans les heures des intervenants » de l'écran
> [Entité](#entité-adm-01), **désactivé par défaut**). Pour un indépendant, l'entreprise est son nom. Désactivé,
> l'agrégat ne garde que des totaux par jour, site et type d'intervenant : le détail par entreprise est calculé à la
> volée sur les passages encore conservés, et après la purge leurs heures restent sous « Sans entreprise ». Activé,
> l'agrégat garde l'entreprise **chiffrée** ; elle est effacée avec les passages (même durée de conservation, purge
> nocturne) et à l'effacement d'une personne (RGPD-04, toute ligne de la même entreprise). Désactiver le réglage
> efface aussitôt les entreprises déjà gardées (journalisé).

**Exports programmés (STA-06)** : **Chaque semaine** (le lundi, pour la semaine passée) ou **Chaque mois** (le 1er,
pour le mois passé), pour un site ou **Tous les sites**, puis **Programmer l'export** ; 5 au plus par administrateur.
L'e-mail ne contient jamais le fichier : il porte un lien qui ne s'ouvre qu'avec votre session (et tant que vous gardez
l'accès aux statistiques), pendant 7 jours et 3 fois au plus. Un e-mail qui n'a pas pu être remis repart au passage
suivant. Chaque envoi et chaque téléchargement sont journalisés.

### Journal (ADM-10, SECU-06)

**Menu :** Pilotage › Journal (permission `audit.read_all` ; la sécurité, avec `audit.read_own`, ne voit que ses
propres actions).

![Journal : filtres, événements, vérification de l'intégrité](images/administration/53-journal.png)

Le journal inaltérable des actions sensibles de l'entité (connexions, rôles, exports, liste de surveillance, purges,
imports, jetons, publications du Studio…).

1. Filtrez par **Compte**, **Action** (ou famille d'actions) et période ; **Afficher les copies automatiques** ajoute
   les copies de la liste d'urgence hors ligne.
2. **Détails** d'un événement : ce qui a changé (« avant » / « après »), sans donnée personnelle.
3. **Exporter** une période (12 mois au plus) en CSV.
4. **Vérifier l'intégrité** : « Journal intact : n événements vérifiés », ou une **ALERTE** si la chaîne d'empreintes
   est rompue (toute modification ou suppression d'un événement la rompt) : prévenez l'exploitant. Sur le serveur :
   `bin/rails "seuil:audit:verify[<slug de l'entité>]"`.

Le Journal montre l'**entité courante** seulement, sans choix d'entité : c'est un choix d'isolation (ADR-0003, une
entité ne lit jamais le journal d'une autre). Pour le journal d'une autre entité où vous avez un rôle, changez d'entité ;
les lectures d'un site partagé y sont tracées des deux côtés.

## 5. Écrans du poste vus par l'administrateur

L'administrateur voit aussi les écrans de l'accueil des visiteurs. Ils sont décrits en détail dans les guides de la
[réception](utilisateur/reception.md), de l'[hôte](utilisateur/hote.md) et de la [sécurité](utilisateur/securite.md) ;
voici ce que chacun montre et ce qu'il doit à vos réglages.

### Accueil

![Accueil : premiers pas et chiffres du jour](images/administration/60-accueil-jour-1.png)

![Accueil : prochaines arrivées et kiosques](images/administration/60-accueil-jour-2.png)

Les chiffres du jour (attendus, sur site, partis), les prochaines arrivées, vos prochaines visites et vos visiteurs sur
site ; les raccourcis **Nouvelle visite**, **Registre**, **Sur site**, **Urgence** ; pour l'administrateur, le bloc
[Kiosques](#kiosques-adm-11).

### Registre

![Registre du jour d'un site](images/administration/61-registre.png)

Les visites du jour du site : arrivées, départs, visiteur sans rendez-vous, registre papier de secours. Filtré par
entrée si le site en a plusieurs ; partagé avec les autres entités de l'accueil si chacune l'a activé dans la fiche du
site ([guide de la réception](utilisateur/reception.md#le-registre-du-site-rec-01)).

### Sur site

![Sur site : qui est présent en ce moment](images/administration/62-sur-site.png)

Qui est sur site en ce moment, mis à jour en direct ; la réception y gère badges, Wi-Fi, étiquettes et départs
([guide de la réception](utilisateur/reception.md#qui-est-sur-site-rec-02-rec-03)).

### Visites, nouvelle visite, fiche d'une visite

![Nouvelle visite : site, type, date, heure, durée, motif, répétition, hôte](images/administration/63-nouvelle-visite-1.png)

![Nouvelle visite : visiteurs et enregistrement](images/administration/63-nouvelle-visite-2.png)

Les visites à venir, en cours et passées ; **Nouvelle visite** (site, type, date, hôte, visiteurs, import d'une liste) ;
la fiche d'une visite (modifier, renvoyer l'invitation, annuler, réponses et documents de pré-visite). Les champs
proposés suivent le [type de visiteur](#types-de-visiteurs-adm-04-adm-05) ; une visite d'un type soumis à approbation
attend la décision avant toute invitation ([guide de la réception](utilisateur/reception.md#préparer-une-visite-vis-01-vis-02)).

### Colis (OPT-01)

![Colis reçus et remis](images/administration/64-colis.png)

Un colis reçu est enregistré, son destinataire prévenu par e-mail et relancé selon le réglage du site, la remise signée ;
un colis refusé se marque rendu.

### Approbations (VIS-16)

![Approbations : visites qui attendent une décision](images/administration/65-approbations.png)

Les visites qui attendent votre approbation : **approuver** envoie les invitations, **refuser** annule la visite et
prévient l'hôte ([guide de l'hôte](utilisateur/hote.md#visites-à-approuver-vis-16)).

### Carnet d'adresses (VIS-10)

![Carnet d'adresses : recherche par début de mot](images/administration/66-carnet.png)

Retrouver un visiteur par le début d'un mot de son nom, de son prénom ou de son entreprise (3 lettres au moins) ;
**Réutiliser** prépare une visite ; un carnet d'une autre solution s'importe en bas de page
([migration](migration-saas.md)). L'administrateur n'y lit pas les carnets personnels des hôtes.

**Corrections du visiteur.** Ce qu'une personne déjà venue corrige à la tablette n'est jamais écrit sur sa fiche : un
bandeau « Corrections du visiteur (n) » en haut du carnet ouvre la liste, champ par champ, avant → après ; **Appliquer
à la fiche** écrit les lignes applicables (jamais une valeur vide), **Ignorer** laisse la fiche telle quelle. Un nouveau
nom ou une nouvelle entreprise repassent par la [liste de surveillance](#liste-de-surveillance-sec-01-à-sec-04). Seul
qui peut modifier la fiche voit ses propositions (carnet partagé : accueil et administrateurs ; carnet personnel : son
hôte) ; une proposition non traitée disparaît avec la purge du passage. Détail (visite enregistrée sous une autre
fiche, doublon possible, accord SMS) : [guide de la réception](utilisateur/reception.md#reprendre-un-visiteur-connu-vis-10).

### Urgence et appel nominal (URG-01 à URG-07)

![Urgence : liste des présents et lancement d'une évacuation](images/administration/67-urgence.png)

La liste des personnes présentes sur le site (visiteurs, employés présents, [employés déclarés](#employés-déclarés-v2-1)),
imprimable en PDF et filtrable par entrée ; le lancement d'une évacuation ou d'un exercice (bouton maintenu
1,5 seconde) ; l'appel nominal aux [points de rassemblement](#bâtiment-points-de-rassemblement-et-entrées). Voir le
[guide de la sécurité](utilisateur/securite.md#lancer-une-évacuation-urg-02-urg-04).

## 6. Annexes

### Permissions des rôles intégrés

Tableau tiré de la définition des rôles intégrés d'Arc Seuil (`lib/seuil/permissions.rb`) ; un rôle personnalisé
combine ces mêmes permissions.

| Permission | Libellé à l'écran | Administrateur | Réceptionniste | Sécurité | Hôte |
|---|---|---|---|---|---|
| `settings.manage` | Paramétrer sites, kiosques, champs et règlements | oui | — | — | — |
| `roles.manage` | Gérer les rôles | oui | — | — | — |
| `audit.read_all` | Consulter tout le journal d'audit | oui | — | — | — |
| `audit.read_own` | Consulter ses actions dans le journal | oui | — | oui | — |
| `visits.read_all` | Voir toutes les visites | oui | oui | oui | — |
| `visits.read_own` | Voir ses visites | oui | oui | oui | oui |
| `visits.create_any` | Pré-enregistrer pour tout hôte | oui | oui | — | — |
| `visits.create_own` | Pré-enregistrer pour soi | oui | — | — | oui |
| `visitors.read_all` | Lire tout le carnet d'adresses | — | oui | — | — |
| `badges.manage` | Émettre et révoquer les badges ; poste d'accueil | oui | oui | — | — |
| `presence.read_all` | Voir qui est sur site | oui | oui | oui | — |
| `presence.read_own` | Voir ses visiteurs sur site | oui | — | — | oui |
| `evacuation.manage` | Lancer une évacuation, faire l'appel | oui | oui | oui | — |
| `watchlist.manage` | Gérer la liste de surveillance | oui | — | oui | — |
| `export.all` | Exporter toutes les données | oui | — | — | — |
| `export.presence` | Exporter les présents | oui | oui | — | — |
| `export.emergency` | Exporter la liste d'urgence | oui | — | oui | — |
| `stats.read` | Voir les statistiques | oui | — | — | — |
| `registry.read_site` | Voir le registre du site | oui | oui | — | — |
| `privacy.manage` | Traiter les demandes d'accès et d'effacement | oui | — | — | — |
| `visits.approve` | Approuver les visites (avant l'invitation) | oui | — | — | — |

### Suspension d'un abonnement (édition Cloud)

Dans l'édition Cloud, un abonnement impayé au-delà du délai de grâce **suspend** l'entité ; l'édition Community n'est
jamais suspendue. La suspension bloque ce qui **ajoute ou étend** (création, modification de la configuration :
réponse « Abonnement suspendu », code 402), jamais ce qui **retire un accès**, **efface une donnée personnelle** ou
sert la **sécurité des personnes** :

- toujours ouverts : liste d'urgence, évacuation et appel nominal ; arrivées et départs au poste d'accueil, badges,
  présence des employés (ils tiennent la liste d'urgence juste) ; alertes de la liste de surveillance et ajout d'une
  personne interdite ; le kiosque et l'API ;
- retraits toujours permis : toute suppression (badge, jeton d'API, rôle, correspondance de groupe, webhook,
  fournisseur ou domaine SSO), révocation d'une tablette, synchronisation de l'annuaire (elle retire les personnes
  parties), désactivation seule d'un webhook ou du fournisseur SSO, révocation d'un accès de support ;
- effacement d'une personne (RGPD-04) toujours permis ;
- connexion : la session, le compte de secours et la connexion unique d'un compte **existant** restent ouverts ; la
  connexion unique ne crée **aucun nouveau compte** pendant la suspension (message « Abonnement suspendu : aucun nouveau
  compte ne peut être créé pour l'instant »), le compte est créé à la première connexion après la levée.

### Glossaire

| Terme | Sens dans Arc Seuil |
|---|---|
| Entité | une société ou un locataire, avec ses réglages, ses visiteurs et son journal ; isolée des autres |
| Site | un bâtiment ; il peut être partagé par plusieurs entités (accueil partagé) |
| Entrée | un point d'accueil d'un site (hall, quai), avec ses tablettes et son lieu d'attente |
| Type de visiteur | visiteur, intervenant, livreur… : formulaire, envois, consignes et parcours propres |
| Parcours | la suite d'écrans de la tablette pour un type de visiteur |
| Brouillon / publication | ce que le Studio prépare / ce que les tablettes affichent |
| Passage | une arrivée et son départ |
| Compte de secours | compte local avec TOTP, sans annuaire, créé sur le serveur |
| Journal | journal d'audit inaltérable des actions sensibles |

### Pour aller plus loin

- [Installation](installation.md) : serveur, connecteurs (`.env`), tablettes, compte de secours.
- [Exploitation](exploitation.md) : sauvegardes, restauration, surveillance, mises à jour.
- [Guide de l'API](api.md) : jetons, points d'accès, webhooks.
- [Migration](migration-saas.md) : reprise des contacts et des règlements d'une autre solution.
- Guides de la [réception](utilisateur/reception.md), de l'[hôte](utilisateur/hote.md), de la
  [sécurité](utilisateur/securite.md) et [procédure papier de secours](utilisateur/secours-papier.md).
