# Guide de l'hôte — Arc Seuil (version 1.0)

Vous recevez des visiteurs : ce guide explique comment les annoncer, suivre vos visites et être prévenu à leur
arrivée. Il complète le [guide de la réception](reception.md) (CDC §7.6). Exemples : sociétés fictives Acme SA et
Globex SA.

## Se connecter

Ouvrez le back-office (`/app`) avec votre compte de l'annuaire de l'entreprise. Le rôle **Hôte** vous est donné par
votre groupe d'annuaire. Vous ne voyez que **vos** visites et **votre** carnet d'adresses.

## Annoncer un visiteur (VIS-01, VIS-02)

**Visites → Nouvelle visite.** Vous êtes toujours l'hôte des visites que vous créez ; pour annoncer un visiteur pour
un collègue, demandez à la réception.

1. Site, type de visite, date, heure (dans le fuseau du site) et durée ; motif facultatif.
2. Un ou plusieurs visiteurs : le nom est obligatoire. Avec une adresse e-mail, le visiteur reçoit l'invitation : QR
   code d'arrivée, fichier agenda `.ics`, plans d'accès et de parking, règlement selon le type de visite, lien pour
   signer le règlement à l'avance et lien pour annuler sa venue.
   Les **SMS** (NOT-07) sont au choix du visiteur lui-même, jamais de l'hôte : son invitation contient un lien « Choisir
   les SMS » où il indique son numéro de mobile, puis reçoit le rappel de la veille et l'accès Wi-Fi par SMS au lieu de
   l'e-mail ; il peut retirer son accord par le même lien. Au kiosque, un visiteur sans rendez-vous peut aussi cocher
   « Recevoir l'accès Wi-Fi par SMS ». Jamais pour une visite de groupe ; l'invitation part toujours par e-mail.
3. Pour une liste (formation, événement), utilisez « Importer une liste » (CSV ou Excel, 500 lignes au plus ;
   modèle téléchargeable).
4. Pour un visiteur qui revient régulièrement, utilisez « Répétition » (chaque jour, semaine ou mois, un an au plus).

Les visiteurs que vous saisissez rejoignent **votre carnet personnel**. Ni vos collègues hôtes ni l'administrateur
ne le voient ; la réception le voit en lecture pour vous aider.

## Annoncer une visite depuis Outlook (VIS-15)

Dans Outlook, invitez la boîte des visites de votre entité (demandez son adresse à l'administrateur) à votre réunion
avec des personnes externes. Quelques minutes plus tard, **Visites** affiche « Invitations Outlook à confirmer » :
« Créer la visite » ouvre le formulaire prérempli (date et heure dans le fuseau du site, durée, objet, participants
externes) ; vérifiez le site et le type, puis enregistrez : les visiteurs reçoivent leur invitation. Si vous déplacez
ou annulez la réunion dans Outlook, la proposition « Appliquer à la visite » ou « Annuler la visite » apparaît ; rien ne
change sans votre clic. « Écarter » oublie une proposition. Vos collègues invités ne deviennent pas des visiteurs.

## Visites à approuver (VIS-16)

Pour certains types de visite, l'administrateur exige l'**approbation d'un responsable** : votre visite s'affiche
« En attente d'approbation » et **aucune invitation ne part** tant que votre responsable (celui de l'annuaire) ou une
personne qui en a le droit ne l'a pas approuvée dans **Approbations**. Approuvée, les invitations partent ; refusée,
elle est annulée et vous recevez un e-mail. Vous pouvez la modifier ou l'annuler pendant qu'elle attend. Personne
n'approuve sa propre demande (quatre yeux) : si aucun approbateur n'est possible, l'écran le dit et la visite n'est pas
créée. Une visite approuvée dont vous changez la date ou l'hôte repasse en attente. Une visite créée depuis une
invitation Outlook suit la même règle.

## Annoncer la visite sur l'intranet (VIS-12, INT-05)

Pour une visite d'entreprise que vos collègues doivent connaître (client, délégation), cochez **Annoncer cette visite
sur l'intranet** dans le formulaire de la visite. Le titre de l'annonce ne contient aucun nom de personne : par défaut
« Visite de » et l'entreprise visiteuse. **Équipes concernées** (facultatif) indique à l'intranet à qui la montrer.
Les noms des visiteurs ne sont publiés que si votre entité l'a activé, et le visiteur en est alors informé dans son
invitation. Une visite annulée disparaît de l'intranet.

## Retrouver un visiteur (VIS-10)

**Carnet d'adresses** : cherchez par nom de famille, nom complet ou entreprise, en entier (les fiches sont
chiffrées : la recherche ne marche pas sur un début de mot). « Réutiliser » prépare une nouvelle visite avec ce
visiteur.

Vos contacts d'une autre solution se reprennent par **Importer un carnet d'adresses**, en bas du carnet, dans *Mon
carnet personnel* ([guide de migration](../migration-saas.md)).

## Mes visites (VIS-09)

**Visites** : « À venir », « En cours » (visiteurs arrivés), « Passées ». Cliquez sur une visite pour l'ouvrir.

Depuis la fiche d'une visite encore attendue :
- **Modifier la visite** (date, heure, durée, motif ; pour une série, « Cette visite seulement » ou « Celle-ci et
  les suivantes ») : vos visiteurs reçoivent un e-mail de mise à jour et un nouvel événement d'agenda ;
- **Annuler la visite** (confirmation demandée) : vos visiteurs sont prévenus par e-mail ;
- **Renvoyer l'invitation** si un visiteur ne la retrouve plus (3 fois par heure au plus).

Si un visiteur annule lui-même sa venue par le lien de son invitation, la visite passe à « Annulée » quand plus
personne ne vient.

## Quand votre visiteur arrive (NOT-01)

Dès que votre visiteur s'enregistre au kiosque, vous recevez un e-mail avec son nom, son entreprise, le site,
l'heure d'arrivée et le lieu où il vous attend. Pour un groupe, l'e-mail indique le nombre de personnes. Par
discrétion, l'e-mail ne contient ni photo, ni coordonnées du visiteur, ni le détail du règlement qu'il a signé.

Votre visiteur a signé le règlement au kiosque, à l'avance par le lien de l'invitation, ou à l'accueil. En partant,
il présente au kiosque le QR code de sortie de son récapitulatif ou de son étiquette, ou il s'annonce à l'accueil.

## Vos visiteurs sur site (REC-02)

**Sur site** : vos visiteurs actuellement présents, mis à jour en direct. Vous ne voyez que **vos** visiteurs, ni
ceux de vos collègues, ni ceux des autres entités.

Selon le type de visite, votre visiteur peut aussi recevoir :
- un **accès Wi-Fi** invité, par e-mail ou à l'écran du kiosque ;
- une **étiquette** avec son QR de sortie ;
- un **badge** temporaire du contrôle d'accès, désactivé à son départ ou à l'heure de fin prévue.

Le badge se désactive à l'heure de fin prévue de la visite, plus une marge : annoncez une durée réaliste, et
modifiez-la tant que la visite est encore attendue.

## En cas d'évacuation

La liste d'urgence et l'appel aux points de rassemblement sont tenus par la sécurité et la réception. Vous n'y avez
pas accès. Rejoignez le point de rassemblement avec vos visiteurs et signalez-vous au responsable du point.

## Mes notifications et mon assistant (NOT-05)

Menu du compte → **Mes notifications** : vous recevez l'avis d'arrivée de vos visiteurs par e-mail, et, si votre
entité a relié Microsoft Teams (NOT-06), aussi ou seulement dans Teams (case « Microsoft Teams » ; au moins un canal
reste coché). L'avis Teams dit qui est arrivé, à quel accueil, à quelle heure et où il attend. Vous pouvez choisir **un assistant**, collègue de votre entité : il
reçoit aussi vos avis et voit, prépare et modifie vos visites (champ « Visite pour » du formulaire), rien de plus. Vous
le retirez à tout moment ; son accès cesse aussitôt. Chaque choix et chaque retrait sont journalisés.

## Pointer ma présence (OPT-02)

Si votre entité ET votre site l'ont activée, la section **Ma présence** apparaît dans « Mes notifications » (menu du
compte) : pointez-y votre arrivée et votre départ. Vous figurez alors sur la liste d'urgence en cas d'évacuation. Vos
pointages sont effacés peu après la journée. Depuis la V2 (02/12), on ne pointe plus à la tablette d'accueil et il n'y a
plus de QR personnel. Indépendamment de tout pointage, l'administrateur peut vous **déclarer sur votre site**
(« Employés déclarés ») : vous êtes alors toujours sur la liste d'urgence de ce site.

Pour votre sécurité, présenter le QR ne vous fait jamais partir : la tablette vous demande **« Je pars »**. Un départ
n'est pas accepté dans les 5 minutes qui suivent l'arrivée (un second passage par habitude ne compte pas), ni pendant
une évacuation : vous restez alors sur la liste d'urgence. Le pointage depuis votre profil est **déclaratif** (rien
ne prouve que vous êtes sur le site) : ne l'utilisez que sur place.

