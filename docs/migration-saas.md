# Migrer vers Arc Seuil depuis une solution SaaS

Ce guide accompagne une entité qui quitte une solution hébergée de gestion des visiteurs pour Arc Seuil (CDC §11.1).
Deux choses se reprennent : le **carnet d'adresses** (les contacts des visiteurs) et les **règlements** à faire signer.
Le reste se configure dans Arc Seuil ou vient de l'annuaire de l'entreprise. Les exemples utilisent les sociétés
fictives Acme SA et Globex SA ; aucun fournisseur n'est nommé : les colonnes ci-dessous sont celles d'un export type.

Le parcours décrit ici est rejoué à chaque intégration continue (`spec/system/migration_saas_spec.rb`, avec les
fichiers d'exemple de `spec/fixtures/files/migration/`).

## Ce qui se reprend, ce qui ne se reprend pas

| Donnée de l'ancienne solution | Dans Arc Seuil |
|---|---|
| Contacts des visiteurs (nom, prénom, entreprise, e-mail, téléphone) | **Import du carnet d'adresses** (ci-dessous) |
| Textes des règlements (sécurité, confidentialité, règlement interne) | **Import Markdown** dans l'écran du règlement (ci-dessous) |
| Utilisateurs, hôtes, services | Annuaire de l'entreprise (synchronisation, [installation](installation.md#annuaire-ldap--active-directory)) ; rien à importer |
| Sites, types de visiteurs, champs des formulaires | Saisis dans l'administration ([guide d'administration](administration.md)) |
| Historique des visites, signatures, photos | **Non repris.** Une signature n'a de valeur que dans le système qui l'a recueillie (version du texte, horodatage, empreinte) ; recopiée, elle ne prouverait plus rien. Gardez l'export complet de l'ancienne solution, chiffré, pendant la durée de conservation que votre entité a fixée, puis détruisez-le. |
| Liste de surveillance | **Non reprise automatiquement** : chaque entrée doit être revue et ressaisie par la sécurité (motif, revue annuelle, SEC-01 et SEC-03). |

## 1. Exporter le carnet de l'ancienne solution

Exportez les contacts en CSV (UTF-8, séparateur `;` ou `,`) ou en Excel `.xlsx`. Gardez seulement ces colonnes et
renommez leur en-tête avec l'un des noms reconnus (une langue au choix, ou le nom technique) :

| Colonne d'un export type | En-tête attendu (FR) | (DE) | (EN) | Technique | Obligatoire |
|---|---|---|---|---|---|
| First name, Given name | `Prénom` | `Vorname` | `First name` | `first_name` | non |
| Last name, Surname, Family name | `Nom` | `Nachname` | `Last name` | `last_name` | **oui** |
| Company, Organization | `Entreprise` | `Firma` | `Company` | `company` | non |
| Email, E-mail address | `E-mail` | `E-Mail` | `Email` | `email` | non |
| Phone, Mobile | `Téléphone` | `Telefon` | `Phone` | `phone` | non |

Le plus simple est de partir du **modèle** : *Carnet d'adresses → Importer un carnet d'adresses → Télécharger le
modèle*, puis d'y coller les colonnes. Toute autre colonne est ignorée.

Limites, les mêmes que pour l'import d'une liste de visiteurs (VIS-07) :
- **500 lignes et 2 Mo au plus par fichier** : au-delà, le fichier est refusé en entier. Découpez un gros export en
  plusieurs fichiers de 500 lignes.
- CSV en **UTF-8** seulement. Dans un tableur, choisissez « CSV UTF-8 » à l'enregistrement.
- Une cellule qui commence par `=`, `+`, `-`, `@` (formule) est refusée ; seul un numéro de téléphone peut commencer par
  `+`.
- Un fichier Excel avec macros ou liens externes, ou anormalement compressé, est refusé.
- 30 envois par heure et par session (15 fichiers, aperçu puis import compris).

## 2. Importer le carnet

**Carnet d'adresses → Importer un carnet d'adresses.**

1. **Carnet** : *Carnet partagé de l'entité* (réception et administration, permission « pré-enregistrer pour tout
   hôte ») ou *Mon carnet personnel* (un hôte importe ses propres contacts).
2. **Fichier à importer** : un aperçu s'affiche aussitôt, **sans rien enregistrer** : nombre de fiches à ajouter, déjà
   présentes, lignes refusées. Les lignes refusées sont listées par numéro et par champ ; leur contenu n'est jamais
   affiché ni journalisé.
3. **Ajouter N fiches au carnet** : l'import est enregistré. L'aperçu et l'import font exactement le même calcul.

Une personne déjà présente dans le carnet visé n'est pas ajoutée une seconde fois : même nom, et même e-mail (ou, sans
e-mail, même entreprise). Une ligne répétée dans le fichier ne compte qu'une fois. Vous pouvez donc réimporter un
fichier sans créer de doublons. Le carnet d'une autre entité n'est jamais lu ni modifié.

Le journal d'audit garde une ligne « visitor_book.imported » avec les seuls comptes (ajoutées, déjà présentes,
refusées) et le carnet visé.

## 3. Reprendre les règlements

Exportez chaque règlement en texte. Si l'ancienne solution ne propose pas de Markdown, copiez le texte dans un fichier
`.md` (UTF-8) : un titre de premier niveau `# Titre` en première ligne, puis le texte. La mise en forme reconnue est
celle de l'éditeur d'Arc Seuil : `## sous-titre`, `- liste`, `1. liste numérotée`, `**gras**`, `*italique*`,
`[lien](https://…)`. Tout le reste (HTML, scripts, images) est affiché comme du texte ou retiré par le serveur.

**Règlements → Nouveau règlement** (ou un règlement existant) :

1. choisissez le **type** (sécurité, confidentialité, règlement interne) ;
2. dans *Reprendre un règlement depuis un fichier Markdown*, choisissez la **langue du fichier**, puis le **fichier** :
   le texte de cette langue est rempli, et le titre aussi si le fichier commence par `# Titre` ;
3. recommencez pour chaque langue (FR, DE, EN) ;
4. relisez, fixez la **validité de la signature**, puis **Enregistrer**. L'aperçu montre le texte tel que les
   visiteurs le verront.

Limites : 20 000 caractères par langue, 200 pour le titre, fichier en UTF-8. Le fichier est lu dans le navigateur ; le
serveur valide et assainit le texte à l'enregistrement, comme une saisie à la main. Modifier le texte d'un règlement
publié crée sa version suivante : les visiteurs signeront la nouvelle version à leur prochaine venue.

## 4. Avant de basculer

- Faites l'import dans une entité de test, ou sur une copie, puis vérifiez quelques fiches à la main.
- Annoncez la date de bascule aux hôtes : les visites déjà pré-annoncées dans l'ancienne solution sont à ressaisir
  (ou à importer comme liste de visiteurs, VIS-07) dans Arc Seuil.
- Imprimez le registre papier de secours et affichez la procédure ([secours papier](utilisateur/secours-papier.md)).
- Après la bascule, fermez les accès à l'ancienne solution et conservez son export comme indiqué plus haut.
