# Guide de la réception — Arc Seuil (version 1.0)

Ce guide décrit le travail de la réception dans Arc Seuil (version 1.0) : préparer les visites, tenir le registre
et le poste d'accueil, suivre qui est sur site, remettre badges, étiquettes et accès Wi-Fi, aider les visiteurs au
kiosque. Il fait partie de la documentation utilisateur du CDC §7.6. L'évacuation et la liste d'urgence sont décrites
dans le [guide de la sécurité](securite.md). Les exemples utilisent les sociétés fictives Acme SA et Globex SA.


## Enregistrement sans contact (KIO-14)

À l'accueil de la tablette, « Continuer sur mon téléphone » affiche un QR code : le visiteur le scanne et fait tout le
parcours (identité, hôte, règlement, signature) sur son propre téléphone ; l'arrivée est enregistrée comme à la
tablette, au nom de ce kiosque, et l'hôte est prévenu. Le code ne sert qu'à **un** téléphone, **une** fois, et expire
après 10 minutes (20 minutes une fois le parcours commencé) ; la tablette n'en reçoit rien et revient à l'accueil. Le
départ se fait toujours à la tablette ou à l'accueil.
## Se connecter

Ouvrez le back-office (`/app`) et connectez-vous avec votre compte de l'annuaire de l'entreprise. Si vous travaillez
pour plusieurs entités (accueil partagé), choisissez l'entité au moment de la connexion : tout ce que vous voyez
ensuite appartient à cette entité seulement. Le rôle **Réceptionniste** vous est donné par votre groupe d'annuaire.

## Préparer une visite (VIS-01, VIS-02)

**Visites → Nouvelle visite.**

1. **Site** et **type de visite** (visiteur, intervenant, groupe, livreur, candidat·e, ou les types créés par votre
   administrateur). Le type décide du parcours au kiosque et des pièces jointes de l'invitation.
2. **Date**, **heure** et **durée**. L'heure s'entend dans le fuseau du site, rappelé à côté du champ.
3. **Motif**, facultatif. Il est chiffré et n'apparaît jamais au kiosque.
4. **Hôte** : tapez trois lettres de son nom, puis choisissez-le dans la liste de l'annuaire. Vous pouvez préparer
   une visite pour n'importe quel hôte de l'entité.
5. **Visiteurs** : nom obligatoire ; prénom, entreprise, e-mail et téléphone facultatifs. « Ajouter un visiteur »
   pour en saisir plusieurs (500 au plus). Pour un type de groupe, indiquez aussi le nombre de participants.
   **Langue du visiteur** (français, Deutsch, English) : proposée d'après son contact du carnet, sinon la langue de
   l'entité ; elle est mémorisée sur son contact et se change aussi en modifiant la visite.
6. **Enregistrer la visite.**

Chaque visiteur qui a une adresse e-mail reçoit une invitation dans **sa** langue (puis le rappel, la modification,
l'annulation et l'accès Wi-Fi dans cette même langue ; il peut la changer sur la page de son lien), avec :
- un **QR code** à présenter au kiosque ;
- un fichier **.ics** pour son agenda ;
- les **plans d'accès et de parking** du site, s'ils ont été déposés ;
- le **règlement** en PDF et, pour un intervenant, la **documentation de sécurité**, selon le type de visite. Un
  groupe ne reçoit aucun règlement ;
- un lien pour **signer le règlement à l'avance** (il n'aura alors pas à signer au kiosque) et un lien pour
  **annuler sa venue**.

### Importer une liste (VIS-07)

Pour un événement, utilisez « Importer une liste » (CSV ou Excel `.xlsx`, 500 lignes et 2 Mo au plus). Téléchargez
d'abord le modèle. Les lignes valables s'ajoutent aux visiteurs déjà saisis ; les lignes refusées sont signalées
par leur numéro et le champ en cause. Un fichier trop gros, protégé par macros ou contenant des formules est refusé
en entier.

### Visites répétées (VIS-06)

Sous « Répétition », choisissez chaque jour (jours ouvrés seulement si besoin), chaque semaine ou chaque mois, un
intervalle et une date de fin, à un an au plus. Le visiteur reçoit une seule invitation pour toute la série ; son
QR code vaut pour chaque occurrence.

### Reprendre un visiteur connu (VIS-10)

**Carnet d'adresses** : vous voyez tout le carnet de l'entité, carnet partagé et carnets personnels des hôtes, en
lecture. La recherche porte sur le nom de famille, le nom complet ou l'entreprise **entiers**, sans tenir compte des
accents ni des majuscules (les fiches sont chiffrées : pas de recherche sur un début de mot). Vous pouvez aussi
chercher par hôte. « Réutiliser » ouvre une nouvelle visite avec ce visiteur déjà rempli.

**Corrections du visiteur** (V2, point 2) : quand une personne déjà venue corrige sa fiche à la tablette, rien n'est
écrit sur sa fiche. Un bandeau « Corrections du visiteur (n) » apparaît en haut du carnet ; il ouvre la liste, champ par
champ, avant → après ; une ligne qui ne sera pas appliquée le dit, avec sa raison (numéro que vous ne pouvez pas
modifier). « Appliquer à la fiche » écrit les lignes applicables (jamais une valeur vide) et le message nomme les champs
écrits ; sans ligne applicable, seul « Ignorer » est proposé. « Ignorer » laisse la fiche telle quelle ; dans les deux
cas la proposition disparaît. Si la personne a coché les rappels par SMS, « Appliquer » pose l'accord, seulement si le
numéro de la fiche peut recevoir des SMS.

Si la tablette a enregistré la visite sous une autre fiche (nom ou e-mail changés) :

- fiche **créée par la tablette** pour ce passage : la visite est rattachée à la fiche montrée seulement si rien ne la
  lie à la fiche créée (signature, alerte, badge, photo, document, autre passage). La fiche créée est alors retirée si
  elle n'a rien d'autre, sinon gardée et marquée « doublon possible ». Si quelque chose les lie, la visite reste où
  elle est, seules les valeurs sont appliquées, et la fiche créée est marquée « doublon possible » ; rien n'est fusionné ;
- fiche **qui existait déjà** (la tablette a reconnu une autre personne) : rien n'est proposé sur la fiche montrée ; la
  proposition éventuelle vise la fiche de la visite, avec les seuls champs que la personne a changés. La tablette
  n'écrit jamais cette fiche, pas même un champ vide.

Si le prénom **et** le nom tapés diffèrent tous deux de la fiche montrée, la tablette traite une autre personne : rien
n'est proposé sur la fiche montrée, et les valeurs qu'elle préremplissait (civilité, entreprise, fonction) ne sont
gardées que si la personne les a changées ; un champ obligatoire ainsi vidé est redemandé. Si un seul des deux a changé
(un nom corrigé), la nouvelle fiche garde ces valeurs.

Un nouvel e-mail applicable est signalé avant d'appliquer : les prochaines invitations iront à cette adresse. Un nouveau nom ou une nouvelle entreprise
repassent par la liste de surveillance. Seul qui peut modifier la fiche voit ses propositions (carnet partagé : accueil
et administrateurs ; carnet personnel : son hôte). Une proposition non traitée disparaît avec la purge du passage.

Pour reprendre les contacts d'une autre solution, utilisez **Importer un carnet d'adresses**, en bas du carnet :
aperçu d'abord, puis import dans le carnet partagé, sans doublon ([guide de migration](../migration-saas.md)).

## Suivre la journée (VIS-09)

**Visites** : trois onglets.
- **À venir** : visites attendues à partir d'aujourd'hui.
- **En cours** : visiteurs arrivés et pas encore partis.
- **Passées** : visites terminées, annulées, absentes, ou attendues un jour précédent.

Cliquez sur une visite pour ouvrir sa fiche (date et heure dans le fuseau du site, statut, hôte, visiteurs).

## Modifier, annuler, renvoyer (VIS-08, NOT-02)

Seule une visite **attendue** peut être modifiée ou annulée.
- **Modifier la visite** : date, heure, durée, motif et hôte. Pour une série, choisissez « Cette visite seulement »
  ou « Celle-ci et les suivantes ». Les visiteurs reçoivent un e-mail de mise à jour avec un nouveau QR code et un
  `.ics` qui remplace l'ancien dans leur agenda. Rien n'est envoyé si rien ne change.
- **Annuler la visite** : cochez la confirmation. Les visiteurs reçoivent un e-mail d'annulation, et l'événement
  disparaît de leur agenda.
- **Renvoyer l'invitation** : par exemple si le visiteur ne la trouve plus. Les anciens liens de signature et
  d'annulation cessent de fonctionner. Limite : 3 renvois par heure pour une même visite.

Un visiteur peut aussi annuler lui-même sa venue par le lien de son invitation. La visite est annulée quand plus
personne ne vient.

Pour protéger la messagerie de l'entreprise, Arc Seuil n'envoie pas plus de 1 000 e-mails aux visiteurs par jour et
par entité. Au-delà, la modification est enregistrée mais le message « aucun e-mail n'a pu partir » s'affiche :
prévenez alors les visiteurs autrement.

## Au kiosque (KIO-01 à KIO-10, KIO-15)

La tablette d'accueil fonctionne seule. Ce que voit le visiteur :
1. **Accueil** aux couleurs de l'entité, choix de la langue (français, Deutsch, English). Sur un accueil partagé,
   il choisit d'abord la société qu'il visite.
2. **« J'ai un rendez-vous »** : il présente le QR code de son invitation à la caméra, ou tape son **adresse e-mail**
   puis touche « Valider » (V2, 02/12 : plus aucune recherche par nom, aucune suggestion pendant la frappe). La tablette
   le salue (« Bonjour Madame Exempla », ou « Bonjour Camille Exempla » sans civilité) et lui demande de confirmer ;
   « Ce n'est pas moi » revient à l'accueil sans rien enregistrer. Un visiteur attendu sans adresse e-mail présente le
   QR de son invitation ou s'adresse à l'accueil (dit à l'écran).
3. **« Je suis déjà venu·e »** : il tape l'adresse e-mail de sa dernière visite. S'il a un rendez-vous aujourd'hui, c'est
   la même suite que le QR. Sinon, **sa fiche s'affiche** (V2, point 2) : civilité, prénom, nom, entreprise et, si
   l'entité l'a activée, fonction, modifiables ; l'e-mail et le téléphone ne sont jamais affichés, seulement leur début
   ou leur fin (« c•••@•••.ch », « •••• 53 ») : il ne les retape que pour les changer. Une phrase l'avertit que ses
   corrections seront vérifiées par l'accueil. Il touche « Continuer » (ou « Ce n'est pas moi », qui revient à
   l'accueil), choisit son motif et son hôte ; l'hôte est prévenu. **La tablette ne modifie jamais sa fiche** : la visite
   porte ce qu'il a déclaré (badge, étiquette, liste d'évacuation, avis à l'hôte) et ses corrections attendent l'accueil
   (voir « Corrections du visiteur »). S'il change son nom ou son e-mail, la visite est enregistrée sous ce qu'il a tapé.
   Plusieurs personnes partagent l'adresse : il touche d'abord son nom (« Camille E. »). Le règlement n'est redemandé que
   s'il a changé ou si sa signature a expiré. Adresse inconnue : « Adresse non trouvée : continuez comme nouveau
   visiteur ».
4. **« Je n'ai pas de rendez-vous »** : il choisit le motif de sa venue, se présente (civilité facultative), puis
   cherche son hôte (trois lettres).
5. **Règlement** à lire jusqu'en bas et à signer au doigt. Cet écran est sauté si sa signature est encore
   valable, par exemple s'il a signé par le lien de l'invitation.
6. **Récapitulatif** : l'hôte est prévenu par e-mail. L'écran salue le visiteur, indique le lieu d'attente et les
   consignes, et affiche un **QR code de sortie** à photographier. Il reste affiché jusqu'à « Terminer ».
7. **« Je quitte le bâtiment »** : il présente son QR code de sortie, ou tape son adresse e-mail puis confirme son
   départ (« Au revoir Monsieur Specimen »).

Bon à savoir :
- Après 5 minutes sans geste (toucher, défilement, clavier), la tablette revient à l'accueil et efface tout ce qui a été
  saisi ; aucun compte à rebours ne s'affiche (V2, 02/12).
- Un groupe s'enregistre en une fois : le responsable indique le nombre de participants. Il n'y a pas de règlement
  à signer.
- Si le réseau de la tablette est coupé, elle affiche « Adressez-vous à l'accueil » : enregistrez alors le visiteur
  au poste d'accueil (ci-dessous). La tablette revient à l'accueil dès que le réseau est rétabli.
- La tablette ne donne jamais accès au back-office ni aux données d'un autre visiteur.
- Selon le type de visiteur, le récapitulatif propose « Imprimer mon badge » (étiquette avec QR de sortie) et indique
  « Votre accès Wi-Fi vous a été envoyé par e-mail » ; un visiteur sans e-mail voit le QR Wi-Fi à l'écran. Pas encore
  au lot 2 : la photo du visiteur.

## Le registre du site (REC-01)

**Registre** : toutes les visites du jour du site choisi (ou d'une autre date), avec leur statut, l'heure prévue,
l'arrivée et le départ, le visiteur, l'hôte et l'entité. Filtres : statut, entité, hôte ; 50 lignes par page.

**Accueil partagé** : les visites des autres entités du hall n'apparaissent que si **chaque** entité a activé le
« registre partagé » pour ce site (réglage de son administrateur), et seulement à 7 jours au plus d'aujourd'hui. Ces
lignes sont en lecture seule et chaque consultation est journalisée. Vous ne pouvez ouvrir que les visites de votre
entité.

## Le poste d'accueil (REC-04)

Depuis le **Registre** (visites du jour) ou **Sur site**, la réception enregistre elle-même les passages, avec les
mêmes effets qu'au kiosque : hôte prévenu par e-mail, badge, Wi-Fi et étiquette selon le type de visiteur.
- **Enregistrer l'arrivée** : sur la ligne d'un visiteur attendu.
- **Visiteur sans rendez-vous** : formulaire du type de visiteur, puis hôte (trois lettres). Pour un groupe, indiquez le
  nombre de participants.
- **Enregistrer le départ** : sur la ligne d'un visiteur présent.

Si le visiteur n'a pas de signature valable du règlement, Arc Seuil le présente avant d'enregistrer l'arrivée. Tendez
la tablette au visiteur pour qu'il signe au doigt, ou cochez « Règlement remis et signé sur papier ». La case est
journalisée, sans image.

**Tâches de l'intervenant (VIS-11)** : pour un type de visiteur qui en a (par exemple un intervenant : permis de feu,
consignes de chantier), Arc Seuil présente la liste avant d'enregistrer l'arrivée. Passez-la en revue avec le
visiteur, cochez chaque tâche, puis enregistrez l'arrivée ; une tâche obligatoire non cochée bloque l'arrivée. Si le
visiteur les a déjà confirmées par le lien de son invitation ou au kiosque, la liste n'apparaît plus.

Ces panneaux (règlement, tâches, code Wi-Fi) s'ouvrent au-dessus de la liste et prennent la main au clavier ; la touche
Échap les ferme et vous ramène au bouton d'où vous êtes parti.

## Qui est sur site (REC-02, REC-03)

**Sur site** : les visiteurs présents du site, mis à jour **en direct** (moins de 5 secondes, sans recharger). Si la
connexion temps réel tombe, la page s'actualise toutes les 5 secondes et l'indique. Filtre par entité. Sur un accueil
partagé, les présents des autres entités suivent la même règle que le registre.

**Exporter en PDF** ou **en CSV** : la liste affichée, horodatée, avec l'entité de chaque ligne. Chaque export est
journalisé, sans les noms. Ces fichiers contiennent des données personnelles : ne les gardez pas plus longtemps que
nécessaire. Pour la sécurité, utilisez plutôt la liste d'urgence ([guide de la sécurité](securite.md)).

## Badges du contrôle d'accès (REC-05, REC-06)

Si le site a le contrôle d'accès actif, un badge temporaire est demandé **automatiquement** à l'arrivée pour les types
de visiteurs qui portent un profil d'accès (intervenant, par exemple). La colonne **Badge** de « Sur site » montre son
état :
- **En cours d'émission**, puis **Actif** ;
- **Échec, nouvel essai prévu** : le contrôle d'accès ne répond pas. Arc Seuil réessaie tout seul (1, 2, 4… minutes,
  pendant 24 h). L'arrivée du visiteur est enregistrée quand même ;
- **Désactivé** : au départ du visiteur, ou à l'heure de fin prévue plus la marge du site (30 minutes par défaut,
  jamais après 23 h 59).

Boutons : **Émettre un badge** (pour un visiteur sans badge, ou **Réessayer** après un échec) et **Désactiver le
badge**. Seuls les profils prévus par le type ou par le bâtiment sont acceptés.

**Bandeau rouge « … badge(s) n'ont pas pu être désactivés »** et étiquette « à vérifier » : un badge devait être
retiré mais le contrôle d'accès n'a pas répondu. Arc Seuil continue d'essayer ; en attendant, **vérifiez et bloquez ce
badge directement dans le système de contrôle d'accès**.

L'étiquette « simulation » signale un badge émis par le simulateur de démonstration : ce n'est pas un vrai badge. Le
connecteur Exos réel reste à valider chez le client (contrat supposé : `config/exos_contract.yml`).

## Étiquettes visiteur (REC-07)

Pour les types de visiteurs qui le prévoient, une étiquette est préparée à l'arrivée : nom, entreprise, hôte, date et
**QR de sortie** (le visiteur le présente au kiosque en partant). Elle ne porte ni e-mail, ni téléphone, ni motif de
la visite. Au kiosque, le visiteur l'imprime par « Imprimer mon badge » ; à l'accueil, **Étiquette** dans « Sur site »
ouvre le PDF : imprimez-le sur l'imprimante d'étiquettes du poste. Le format (62 × 100 mm par défaut) se règle par
site.

## Wi-Fi invité (NOT-03, INT-04)

Si le site remet un accès Wi-Fi et que le type de visiteur le prévoit (jamais pour un groupe), le visiteur reçoit à
l'arrivée un e-mail avec le nom du réseau, le mot de passe et un QR code à scanner. S'il n'a pas d'adresse e-mail,
le kiosque affiche l'accès sur le récapitulatif. À l'accueil, le bouton **Wi-Fi** de « Sur site » affiche l'accès
pour le lui montrer.

Sans contrôleur Wi-Fi relié à Arc Seuil, l'accès est la **phrase du jour** du réseau invité, la même pour tous les
visiteurs de la journée. L'administrateur la génère dans Arc Seuil, la pose sur le réseau, puis l'active. Elle ne peut
pas être retirée au départ d'un visiteur. Tant qu'aucune phrase n'est active pour la journée, aucun accès n'est
remis.

## Registre papier de secours (DISP-04)

Une fois par mois, imprimez le **registre papier de secours** de chaque site (Registre → « Registre papier de secours
(PDF) ») et gardez un stock à l'accueil avec des règlements imprimés. Pendant une panne d'Arc Seuil, suivez la
[procédure papier de secours](secours-papier.md).

## Colis (OPT-01)

Menu **Colis** (réception et administrateur). Pour chaque colis reçu :

1. cherchez le **destinataire** (3 lettres au moins : seuls les collaborateurs de votre entité apparaissent) ;
2. indiquez le **transporteur** et, si vous le souhaitez, la **référence d'envoi** et une **photo de l'étiquette**
   (prise avec la tablette ; elle est réduite et ses métadonnées, dont la position, sont retirées) ;
3. **Enregistrer et prévenir** : le destinataire (et son assistant, s'il en a un) reçoit un e-mail qui cite le
   transporteur et le site, jamais la référence ni la photo. Sans adresse e-mail, l'écran vous le dit : prévenez la
   personne autrement.

Tant que le colis n'est pas retiré, un rappel part toutes les 24 heures (réglage du site), trois fois au plus. À la
remise, touchez **Remettre** : la personne signe au doigt ; si un collègue vient le chercher, notez son nom. Un colis
refusé ou repris par le transporteur se marque **Rendu au transporteur**. Les colis remis ou rendus restent visibles
7 jours, puis sont effacés 90 jours après leur remise (règle de conservation « Colis »). Un colis jamais retiré est tenu pour
abandonné : il est effacé 90 jours après sa réception, avec la photo de son étiquette.
