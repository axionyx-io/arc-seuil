# Guide de la sécurité — Arc Seuil (version 1.0)

Ce guide est destiné au service de sécurité, à la réception et aux responsables d'évacuation. Il couvre la liste de
surveillance et ses alertes, la liste d'urgence, l'évacuation (réelle ou exercice), l'appel nominal aux points de rassemblement et la marche à suivre quand
le réseau ou les serveurs sont indisponibles (CDC §5.5, §7.3, §7.6). Il complète le [guide de la réception](reception.md).
Exemples : sociétés fictives Acme SA et Globex SA, qui partagent le « Hall commun ».

## Qui peut faire quoi

| Rôle (groupe d'annuaire) | Liste d'urgence | Lancer ou terminer une évacuation | Appel nominal | PDF de la liste |
|---|---|---|---|---|
| Sécurité | oui | oui | oui | oui |
| Réceptionniste | oui | oui | oui | oui |
| Administrateur | oui | oui | oui | oui |
| Hôte | non | non | non | non |

**Bâtiment partagé** : pendant une évacuation, la liste d'urgence et l'appel nominal couvrent **toutes les entités du
site**. Par exemple, la sécurité d'Acme voit aussi les visiteurs de Globex, parce qu'il s'agit de mettre des personnes
à l'abri. Chaque lecture est journalisée. Hors évacuation, vous ne voyez que les présents de vos entités.

## La liste de surveillance (SEC-01, SEC-03)

**Liste de surveillance** (rôles Sécurité et Administrateur seulement ; la réception et les hôtes ne la voient pas,
même dans le menu) : les personnes **interdites** d'accès et les **VIP** de votre entité, avec nom, entreprise, motif
et photo facultative. Ces données sont chiffrées. **Chaque ouverture** de la liste ou d'une fiche est inscrite au
journal d'audit ; il n'existe aucun export.

- **Ajouter** une entrée : nom obligatoire, prénom et entreprise conseillés (ils servent au rapprochement), type
  (Interdit ou VIP), motif.
- **Revue annuelle** : une entrée non revue depuis un an est signalée par un bandeau. Confirmez-la après revue
  (« Confirmer après revue »), modifiez-la ou supprimez-la. La durée de revue se règle dans *Conservation des données*.

## Liste partagée sur un accueil commun (SEC-04)

Sur un site partagé, chaque administrateur peut cocher « Partager notre liste de surveillance… » dans la fiche du site.
La liste partagée n'est contrôlée qu'à l'**arrivée** (kiosque ou accueil), quand la personne est là : une pré-annonce ou
un import ne contrôle que la liste de votre entité, pour qu'aucune entité ne puisse sonder la liste d'une autre.
Le partage n'existe qu'entre entités qui l'ont **toutes deux** activé, et cesse dès que l'une le retire. Quand un
visiteur d'Acme correspond à une entrée de la liste de Globex, la sécurité d'**Acme** reçoit l'alerte habituelle,
marquée « une entrée de la liste partagée de Globex SA » : jamais le nom inscrit, ni le motif, ni rien d'autre de la
liste de Globex. Globex n'en est pas avertie. Chaque contrôle qui lit une liste partagée est journalisé des deux
côtés : chez Acme (lecture d'une autre entité) et chez Globex (« liste consultée » : le site et l'entité qui consulte,
sans visiteur ni résultat). Cocher ou décocher le partage est journalisé dans l'entité qui le fait.

## Les alertes (SEC-02)

Arc Seuil compare chaque visiteur à la liste de votre entité **quand la visite est pré-annoncée** (y compris par
import), **à l'arrivée** au kiosque ou au poste d'accueil. Le rapprochement porte sur le nom et l'entreprise, et
reconnaît aussi un nom approchant (faute de frappe) ; une entreprise différente n'est pas confondue.

**Seuils de rapprochement** (contrôle du 28/11) : un nom identique (sans accents, casse ni espaces) correspond
toujours. Sinon, la ressemblance des noms (« nom prénom », mesure de Jaro-Winkler) doit atteindre **0,92**, et, quand
le visiteur ET l'entrée ont une entreprise, la ressemblance des entreprises doit atteindre **0,85**. Exemple de
**faux négatif** : l'entrée « Inexistante », visiteur « Société Inexistante Sàrl » avec un prénom mal orthographié :
les entreprises se ressemblent trop peu (mots en plus) et la correspondance approchante n'est pas faite. Saisissez donc
l'entreprise telle qu'elle est écrite d'ordinaire, ou laissez-la vide dans l'entrée pour ne rapprocher que le nom.
Les seuils ne se règlent pas à l'écran : ce sont des constantes du code (`THRESHOLD` et `COMPANY_THRESHOLD` de
`app/services/watchlist_check.rb`), à changer par l'exploitant avec la suite de tests (`spec/requests/app/watchlist_alerts_spec.rb`, `spec/system/parcours/watchlist_checks_spec.rb`).

- Le **visiteur ne voit rien** : le kiosque répond exactement de la même façon, avec ou sans correspondance.
- Pour une personne **interdite**, le badge automatique est **retenu** : il n'est pas émis tant que la sécurité n'a
  pas tranché. Si le contrôle lui-même échoue, le badge est aussi retenu (par prudence).
- La sécurité est prévenue **en direct** dans *Liste de surveillance → Alertes*, et par un e-mail **sans nom** qui
  invite à ouvrir Arc Seuil.
- Dans l'alerte, vous voyez l'entrée concernée, le site, l'hôte et l'heure d'arrivée. Choisissez **Lever (fausse
  alerte)** (le badge est alors libéré) ou **Confirmer** (la personne est bien celle de la liste : appliquez votre
  procédure). Chaque lecture et chaque décision sont journalisées.

## La liste d'urgence (URG-01)

Ouvrez le menu **Urgence** et choisissez le site. La liste contient les visiteurs et intervenants **présents**, c'est-à-dire
arrivés et pas encore partis. Pour chacun, elle indique l'entreprise, l'hôte, l'entité et l'heure d'arrivée. Pour un groupe,
le nombre de participants est indiqué. La page se met à jour toute seule toutes les 5 secondes.

**Imprimer la liste (PDF)** : le PDF est produit par le serveur. Il porte l'heure de génération et, pendant une
évacuation, un bandeau **ÉVACUATION** ou **EXERCICE**. Chaque impression est journalisée (sans les noms). Le PDF
reste disponible quand le contrôle d'accès, la messagerie ou le Wi-Fi sont en panne : la liste ne dépend d'aucun
de ces systèmes.

## Lancer une évacuation (URG-02, URG-04)

1. **Urgence**, choisissez le site.
2. Choisissez entre **exercice** et **alarme réelle** avec la case « Exercice (pas une alarme réelle) ». Elle est
   **cochée par défaut** : décochez-la seulement pour une alarme réelle.
3. **Maintenez appuyé le bouton pendant 1,5 seconde** (« Lancer l'exercice » ou « LANCER L'ÉVACUATION »). Un appui bref
   ne déclenche rien, ce qui évite les déclenchements par erreur. Il n'y a pas de fenêtre de confirmation.

Ensuite :
- un **chronomètre** démarre (calé sur l'heure du serveur, identique sur tous les écrans) ;
- un bandeau **EXERCICE** (ou **ÉVACUATION EN COURS**) apparaît sur toutes les vues de l'évacuation et sur le PDF ;
- la liste couvre tout le site, avec l'état de chaque personne : « En sécurité (point) », « Sorti à … » ou « Non
  retrouvé » ;
- les compteurs donnent le total sur site, le nombre de personnes en sécurité ou sorties et le nombre de non retrouvés.

Il ne peut y avoir **qu'une évacuation ouverte par site** : si deux personnes appuient en même temps, une seule
évacuation est créée, et la seconde personne rejoint celle qui est en cours. **Terminez toujours un exercice** : un exercice resté
ouvert empêche de lancer une évacuation réelle sur le même site, tant qu'il n'est pas terminé.

Un **exercice** ne déclenche aucune action extérieure : pas d'appel au contrôle d'accès, pas d'e-mail, pas de SMS.
Exercices et évacuations réelles restent distingués dans l'historique.

**Terminer l'évacuation** (bouton rouge, confirmation) clôt l'évacuation pour tout le site. L'appel nominal passe
alors en lecture seule.

## SMS d'évacuation aux visiteurs présents (URG-07)

Pendant une **évacuation réelle**, l'écran d'urgence propose « Envoyer le SMS d'évacuation aux visiteurs présents »
(appui maintenu de 1,5 s, comme le déclenchement). Chaque personne encore enregistrée sur le site, toutes entités
confondues, qui a un numéro de téléphone valide reçoit un texte fixe dans la langue de son entité : évacuation en cours
sur le site, sortie la plus proche, point de rassemblement, consignes du personnel. Aucun nom. La liste est arrêtée au
moment de l'appui et l'envoi se fait en arrière-plan : l'appel nominal reste utilisable pendant l'envoi, et l'écran
montre l'avancement. Les SMS ordinaires (rappels, Wi-Fi) ne peuvent jamais épuiser l'alerte : elle n'entre dans aucun
plafond et part au plus une fois par personne. Si des SMS ne sont pas partis (passerelle indisponible), « Renvoyer aux
non prévenus » les renvoie, ainsi qu'aux personnes arrivées depuis ; une fois tout parti, l'écran dit à quelle heure
et à combien de destinataires. Les présents sans numéro utilisable sont comptés : appelez-les de vive voix.

Pendant un **exercice**, rien ne part, sauf si vous cochez « Envoyer aussi pendant cet exercice » : seuls les
visiteurs qui ont eux-mêmes accepté les SMS (lien de leur invitation ou kiosque) reçoivent alors un vrai SMS. Les numéros d'un pays non autorisé ne
reçoivent rien. La passerelle SMS doit être reliée (voir l'administrateur) ; en simulation, rien ne part réellement.

## Appel nominal aux points de rassemblement (URG-03)

Chaque responsable de point ouvre **Faire l'appel** sur son smartphone ou sa tablette, connecté avec son compte :

1. Choisissez **votre point de rassemblement**. Les points sont définis par l'administrateur, pour chaque site
   (Administration → Sites → Points de rassemblement, en FR/DE/EN).
2. Cherchez un nom au besoin.
3. **Touchez une personne** pour la marquer « en sécurité » à votre point. Touchez-la de nouveau pour annuler
   (en cas d'erreur).

Ce qui se passe ensuite :
- Les marquages s'affichent sur tous les appareils, à tous les points, en moins de 5 secondes. Une personne marquée
  à l'autre point apparaît comme telle chez vous.
- Si deux responsables marquent la même personne en même temps, le premier marquage est gardé, sans doublon.
- Les personnes déjà sorties avant l'appel sont signalées « Sorti avant l'appel ».
- Le haut de l'écran affiche en permanence le nombre de personnes en sécurité et le nombre de personnes restant à retrouver.
- Si la connexion temps réel tombe, l'écran se met à jour quand même toutes les 5 secondes.

Après l'appel, transmettez **aux secours** la liste des non retrouvés : écran **Urgence** ou PDF.

## Mode dégradé : réseau ou serveur indisponible (URG-05, DISP-02, DISP-03, DISP-04)

### Copie hors ligne sur le poste d'accueil

Sur le poste d'accueil connecté avec un rôle Sécurité, Réceptionniste ou Administrateur, Arc Seuil garde **la dernière
liste d'urgence en PDF**, une par site. La copie est renouvelée à l'ouverture du back-office, puis toutes les
15 minutes tant que le back-office reste ouvert, et plus tôt quand elle approche de son échéance (une minute avant).
Juste après minuit (heure du site), une nouvelle copie remplace celle de la veille en moins d'une seconde, si le réseau
est là.
- Si le réseau ou le serveur tombe, ouvrez le back-office comme d'habitude (`/app`). Une page « hors ligne » propose
  le dernier PDF de chaque site, **avec son heure**. La liste reflète les présents à cette heure : les arrivées et les
  départs plus récents n'y figurent pas.
- Gardez donc le back-office **ouvert** sur le poste d'accueil pendant la journée : c'est ce qui tient la copie à jour.
- La copie est **chiffrée et liée à votre session** sur ce poste. Elle est effacée à la déconnexion et quand vous
  changez d'entité. Elle n'est jamais gardée pour un compte Hôte. Si la session est refusée (compte désactivé, droit
  retiré, session coupée par un administrateur), la copie n'est effacée que lorsqu'un onglet du back-office est
  ouvert **en ligne** sur le poste, ou à la page de connexion. Sinon, elle reste lisible jusqu'à son échéance, car le
  serveur ne peut pas joindre un poste hors ligne. À la fin de la session, elle devient illisible.
- Chaque copie vaut **8 heures au plus**, et jamais au-delà de la fin de la journée du site. Cette durée suit l'heure
  du **serveur** : une horloge mal réglée sur le poste ne l'allonge ni ne la raccourcit.
- Le poste doit accéder à Arc Seuil en HTTPS : sans HTTPS, le navigateur refuse de garder une copie hors ligne.

**Poste partagé** : tant que votre session est ouverte sur le poste, quiconque utilise ce navigateur peut afficher la
copie hors ligne, exactement comme il pourrait ouvrir le back-office en ligne. Déconnectez-vous en quittant
l'accueil et verrouillez la session de l'ordinateur.

### Procédure papier de secours (DISP-04)

Si ni Arc Seuil ni la copie hors ligne ne sont disponibles, l'accueil passe au **registre papier de secours** :
feuille vierge à imprimer d'avance (Registre → « Registre papier de secours (PDF) »). Préparation, tenue pendant la
panne, évacuation et ressaisie au retour : [procédure papier de secours](secours-papier.md).

Recommandation : imprimez la liste d'urgence au début de chaque demi-journée.

## Conseils pour l'exercice d'évacuation

- Avant l'exercice, vérifiez que chaque site a **au moins deux points de rassemblement** définis et qu'au moins un
  responsable par point peut se connecter sur son téléphone.
- Lancez toujours un exercice avec la case « Exercice » **cochée**, et vérifiez le bandeau EXERCICE avant d'annoncer
  quoi que ce soit.
- Pendant l'exercice, comparez les compteurs entre les deux points : ils doivent être identiques à quelques
  secondes près.
- À la fin, imprimez le PDF (bandeau EXERCICE) pour le compte rendu, puis **terminez l'évacuation**.

## Rapport après évacuation (URG-06)

À la fin d'une évacuation (réelle ou exercice), l'écran **Urgence** affiche le rapport de la dernière évacuation des
7 derniers jours : durée, présents, en sécurité, sortis et non pointés. **Rapport en PDF** donne en plus la liste des
non pointés de votre entité et la répartition par point de rassemblement ; les personnes des autres entités d'un
bâtiment partagé y sont comptées, jamais nommées (elles le sont dans le rapport de leur entité). Chaque rapport ouvert
est journalisé.

## Employés sur la liste d'urgence (OPT-02)

Si votre site a activé la présence des employés, la liste d'urgence et l'appel nominal comptent aussi les employés
pointés, marqués « Employé·e ». Par prudence, un employé qui n'a pas pointé son départ reste sur la liste pendant
24 heures après son arrivée, y compris la nuit : un employé de nuit est donc bien listé, mais un employé parti sans
pointer peut apparaître « non pointé ». Pendant une évacuation, aucun départ ne s'enregistre ni à la tablette ni depuis
le profil : marquez les employés retrouvés à leur point de rassemblement comme les visiteurs.

