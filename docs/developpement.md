# Guide de développement

Ce guide complète `docs/installation.md` (installation) et `docs/architecture.md`. Il réunit les règles de travail
qui ne se voient pas dans le code.

## Règles du projet

Les commentaires du code renvoient à ces règles par leur numéro (« docs/developpement.md, règle 1 »).

1. **Isolation des entités.** Jamais `ActsAsTenant.without_tenant` hors `CrossTenant::*`, `KioskApp::SiteScope`,
   maintenance, seeds et tâches (cop `Seuil/NoWithoutTenant`). Toute nouvelle table métier porte `tenant_id` et le
   concern `TenantScoped`, avec sa fabrique et son constructeur dans `spec/isolation/dataset.rb` (sinon `spec/isolation`
   échoue). Tables sans `tenant_id` : `tenants`, `sites`, `kiosks`, `users` ; tables techniques qui portent `tenant_id`
   sans être scopées : liste blanche justifiée dans `spec/isolation/structure_spec.rb`.
2. **Routes vérifiées.** Toute nouvelle route de `/app`, `/api/v1`, `/kiosk` ou `/visit` est déclarée dans
   `spec/isolation/routes.yml` et vérifiée avec des identifiants d'une autre entité.
3. **Données personnelles.** Jamais de donnée personnelle dans un journal ; champs sensibles chiffrés (`encrypts`),
   recherche par `name_normalized` ; jamais d'identifiant séquentiel dans une URL (`public_id`, jeton signé ; ADR-0004).
4. **Journal d'audit.** Toute action sensible (connexion, rôles, exports, liste de surveillance, purges, révocations,
   lectures inter-entités) passe par `Seuil::Audit.record`, l'action ajoutée au catalogue.
5. **Relecture humaine** obligatoire pour toute modification de l'authentification, des rôles, de l'isolation, du
   chiffrement ou de la liste de surveillance. Les ADR ne changent pas sans accord écrit d'Axionyx.
6. **Docker.** `-u $(id -u)` sur tout montage ; jamais `docker volume prune`, jamais `--remove-orphans`.
7. **Produit générique.** Aucun client nommé : exemples Acme SA et Globex SA ; aucun secret ni adresse interne.
8. **CI verte.** `bin/ci` vert avant tout commit ; une suite stable (vérifier sur plusieurs graines un test qui paraît
   fragile).

Conventions qui en découlent :

- **Sécurité des pages** : CSP sans script ni style en ligne hors développement ; tout style passe par une feuille
  (`spec/requests/no_inline_script_spec.rb`, `spec/system/csp_violations_spec.rb`).
- **Tests liés à l'heure** : `:midday` dès qu'un exemple dépend du jour du site ; jamais une date fixe qui deviendra
  passée ; `:frozen_clock` pour toute limite de débit. Une interface qui compare à « maintenant » prend l'heure du
  serveur, jamais l'horloge du poste.
- **Exigences citées** : chaque spec cite les identifiants d'exigence qu'elle couvre (`# Exigences couvertes : …`).
- **Après une migration** : `bin/rails seuil:erd` ; après un changement d'API : `bin/rails rswag:specs:swaggerize`
  (la CI vérifie la fraîcheur des deux).

## Migrations et `db/structure.sql`

Le schéma de référence est `db/structure.sql` : la base de test et toute installation neuve le chargent tel quel,
triggers d'ajout seul compris (journal d'audit, signatures).

**Une migration ne réécrit jamais ce fichier en development** (`dump_schema_after_migration` désactivé, sauf
`SEUIL_SCHEMA_DUMP=1`) : il est tenu à la main. Le 13/11 et le 14/11, avec l'ancien client MariaDB de l'image,
`bin/ci` migrait la base de dev puis rechargeait en test un dump portant un en-tête « sandbox », des
`AUTO_INCREMENT=`, des `DEFINER` et un commentaire `/*application='Seuil'*/` dans les triggers ; les triggers d'ajout
seul ne se chargeaient plus et leurs specs échouaient.

Ce qu'écrit le client MySQL **Oracle** 8.4.11 de l'image (mesuré le 10/12 par un essai d'installation en conteneurs,
base neuve chargée par `db:schema:load`) :

- sortie brute de `mysqldump` (arguments de Rails) : **seuls 8 `DEFINER=`** (un par trigger) ; aucun en-tête
  « sandbox », aucun `AUTO_INCREMENT=`, aucun `/*application=`, aucun en-tête « -- MySQL dump ». Les `DEFINER` sont
  retirés par `lib/tasks/seuil.rake`, qui retire aussi les `AUTO_INCREMENT=n` s'il y en a (la mesure porte sur une
  base neuve, sans lignes) ;
- après ce nettoyage, le dump diffère encore de `db/structure.sql` par 148 lignes de diff (ancienne et nouvelle
  écriture comptées chacune), toutes dans 4 catégories :
  1. `/*!40101 SET character_set_client = utf8mb4 */;` devient `/*!50503 … */;` (122 lignes) ;
  2. `/*!40101 SET NAMES utf8mb4 */;` devient `/*!50503 … */;` (2 lignes) ;
  3. trigger sur une ligne : `*/;;` en fin de ligne au lieu de la ligne suivante (16 lignes) ;
  4. corps composé : `END` suivi de `*/;;` devient `END */;;` (8 lignes).

  Ces 4 formes sont équivalentes au chargement : `Seuil::StructureTriggers` lit les deux écritures des triggers à
  l'identique (`spec/lib/seuil/structure_triggers_spec.rb`), et les 4 schémas chargés par l'ancien client MariaDB et
  par le client Oracle donnent les mêmes objets (mesuré le 10/12 par un essai d'installation en conteneurs) ;
- `mysqldump` signale « Access denied; you need (at least one of) the PROCESS privilege(s) … when trying to dump
  tablespaces » pour le compte de migration : avertissement sans effet, le dump est complet. La sauvegarde
  (`bin/backup`, `bin/community-backup`) passe `--no-tablespaces` et ne l'écrit pas.

Pour ajouter une migration :

1. écrire la migration (horodatage libre, jamais déjà pris par une autre branche) et la lancer :
   `bin/dc bin/rails db:migrate` ;
2. reporter **à la main** le changement dans `db/structure.sql` : colonnes, table ou index au bon endroit, et la version
   en tête de la liste `INSERT INTO schema_migrations` ;
3. vérifier : `bin/dc bin/rails seuil:erd`, puis les specs du modèle et `spec/models/audit_event_spec.rb` (triggers).

Si un dump complet est vraiment nécessaire : `SEUIL_SCHEMA_DUMP=1 bin/dc bin/rails db:schema:dump` sur une base
neuve (`db:schema:load`), puis relire le diff ligne à ligne : ne garder que le changement voulu, et laisser les
4 catégories ci-dessus dans l'écriture déjà présente du fichier.

**Garde de la CI** (indépendante du client : elle compare des empreintes et des numéros de version, jamais une sortie
de `mysql` ou de `mysqldump`) : `bin/ci` prend l'empreinte de `db/structure.sql` avant toute migration (`bin/structure-guard
record`) et échoue si le fichier a changé après les bases de development ou en fin de CI (`bin/structure-guard check`).
Dans ce cas, restaurer le fichier (`git checkout db/structure.sql`) et chercher la tâche `db:*` qui l'a écrit.
Elle échoue aussi si une migration de `db/migrate` n'est pas reportée dans l'`INSERT` de `schema_migrations` de
`db/structure.sql`, ou si cet `INSERT` cite une version sans fichier (`bin/structure-guard versions`).

## Client MySQL de l'image

Les images (étages `base` et `production` du `Dockerfile`) embarquent `mysql`, `mysqldump` et `mysqladmin` du client
**Oracle**, copiés de l'image officielle `mysql` figée par son empreinte (`ARG MYSQL_CLIENT_IMAGE`, même version que le
serveur de `compose.yaml` et `compose.community.yaml`). Le client MariaDB de Debian n'est plus installé : il ne connaît
pas `--ssl-mode`, que Rails passe à `db:schema:load`, `dbconsole` et `db:schema:dump`, et son `--ssl` retombe en clair.
`mysql2` reste lié à `libmariadb3`.

Le build vérifie, pour chaque étage : aucune bibliothèque manquante (`ldd`), la version de chaque binaire égale à celle
de l'empreinte et « MySQL Community Server - GPL », aucun binaire `mariadb*` restant.
`spec/config/dockerfile_mysql_client_spec.rb` vérifie la cohérence des fichiers.

Mettre à jour le client (nouvelle version du serveur) :

1. lire l'empreinte de l'index multi-architecture : `docker buildx imagetools inspect mysql:<version>` (ligne
   `Name:` du haut ; vérifier qu'elle liste `linux/amd64` et `linux/arm64/v8`) ;
2. changer **ensemble** `ARG MYSQL_CLIENT_IMAGE=mysql:<version>@sha256:<index>` dans le `Dockerfile` et `image:` du
   service `mysql` dans les deux fichiers compose ;
3. construire les images : le build échoue si une bibliothèque manque ou si la version ne suit pas ;
4. lancer `bin/ci-fresh` (installation neuve).

Le build tire l'image `mysql` de **Docker Hub** (comme les autres images de base) : `bin/ci-fresh` et toute
construction neuve ont besoin d'y accéder, ou d'un miroir qui sert la même empreinte.

**arm64 : non prouvé à l'exécution.** L'émulation n'est pas installée sur la machine de construction, et son
installation sur le noyau de l'hôte n'est pas autorisée. Seule une vérification statique a été faite, le 10/12 :
les 3 binaires arm64 de l'empreinte demandent au plus `GLIBC_2.34` et `GLIBCXX_3.4.29`, et
toutes leurs bibliothèques et versions requises existent dans Debian 12 arm64 (`GLIBC_2.36`, `GLIBCXX_3.4.30`) ;
dépendances vérifiées statiquement, non exécuté.

## Ajouter une action ou une valeur au journal d'audit (ADM-10)

Après tout ajout à `Seuil::Audit::ACTIONS` ou tout nouvel appel `Seuil::Audit.record` qui écrit une valeur codée
(`"scope" => "…"`, `"type" => "…"`) : `bin/dc bin/rails seuil:audit_catalog` réécrit
`app/frontend/app/audit_catalog.json` (spec/lib/seuil/audit_catalog_spec.rb échoue s'il est périmé), puis ajouter les
libellés FR/DE/EN de l'action (`app.audit.labels`), du champ (`app.audit.fields`) et de la valeur
(`app.audit.values.<champ>.<valeur>`, `app.audit.scope_values` pour `scope`) : `AuditLogCatalog.spec.ts` échoue sinon
(« employee_presence » et « evacuation_report » affichés tels quels).
L'export CSV du journal ajoute, après les codes, l'action et l'objet libellés dans la langue de l'utilisateur
(`audit_events.actions.<action>` et `audit_events.subjects.<modèle>` de `config/locales/*.yml`, mêmes textes que
l'écran) : spec/requests/app/audit_export_labels_spec.rb échoue pour une action ou un type d'objet sans libellé serveur
.

## Ajouter une langue (KIO-02)

Les langues d'Arc Seuil sont celles dont les fichiers de traduction existent ; aucune liste n'est à tenir à jour dans
le code (CDC l. 292-293, « ajout d'une langue par simple fichier de traduction »). Pour ajouter l'italien (`it`) :

1. **Serveur** : copier `config/locales/fr.yml` en `config/locales/it.yml`, remplacer la première ligne `fr:` par
   `it:`, mettre `language_name: Italiano` (le nom de la langue, écrit dans cette langue), puis traduire les valeurs.
2. **Interface** : copier `app/frontend/locales/fr.json` en `app/frontend/locales/it.json`, mettre
   `"language_name": "Italiano"`, puis traduire les valeurs.
3. **Vérifier et activer** : `bin/dc bundle exec i18n-tasks health` et `npx vitest run app/frontend/lib/locales.spec.ts`
   (mêmes clés dans toutes les langues) ; redémarrer l'application ; chaque entité coche ensuite « Italiano » sur l'écran
   « Entité » pour la proposer au kiosque et dans ses textes (types de visiteur, règlements, sites, e-mails).

La langue est découverte au démarrage : côté serveur par `config/application.rb` (fichiers `config/locales/<code>.yml`),
côté interface par `app/frontend/lib/i18n.ts` (fichiers `app/frontend/locales/<code>.json`). Le français reste la langue
par défaut et la langue de repli. Preuve automatique : `spec/system/ajout_langue_spec.rb` (tag `:langue_ajoutee`), à lancer
dans un arbre jetable où `it.yml` et `it.json` existent, avec `SEUIL_LANGUE_AJOUTEE=1`.

## Import PDF : moteur, banc de fidélité et PDF pièges (V2 point 16)

- Code : `app/frontend/lib/pdf_import/` (`extract` lit les glyphes et les traits par pdf.js, `layout` reconstruit
  titres, listes, tableaux, colonnes et images, `checks` refuse, `document` mène au SeuilDoc du profil, `options` fixe
  les options de pdf.js : aucune ressource extérieure, aucun script, images plafonnées à 16 millions de pixels). pdf.js
  n'est chargé qu'au clic (import dynamique, Worker de même origine) : jamais dans le paquet du kiosque.
- Banc : `spec/fixtures/pdf_import/src/*.html` sont les vérités ; leurs PDF sont imprimés par le Chromium de l'image
  (`script/pdf_import/print_bench.sh [nom…]`). `bench.spec.ts` exige 100 % des caractères (aucun perdu, aucun ajouté)
  et 100 % de l'ordre des mots après la normalisation écrite en tête du fichier, et la structure exacte. Tout nouveau
  cas de mise en page : un HTML de plus, imprimé, et le banc reste à 100 %.
- PDF pièges (`script/pdf_import/make_traps.py`, sans dépendance) : page scannée dans un PDF mixte, bombe d'image,
  mot de passe, tronqué, corrompu ; `91_piege_js.pdf` (JavaScript à l'ouverture) est écrit à la main.
- Spec système : `spec/system/admin/pdf_import_spec.rb` (vrai navigateur, vraie CSP) ; robot CSP et clavier avec le
  dialogue ouvert (`csp_violations_spec.rb`, `keyboard_spec.rb`).

## Tests : passe Safari (WebKit)

La borne tourne sur Safari iPad ; l'image de test normale n'a que Chromium. La passe Safari rejoue dans le moteur WebKit
de Playwright les parcours complets de la borne et le back-office le plus utilisé (`spec/system/webkit/*_spec.rb`, tag
RSpec `:webkit`) : iPad paysage 1024×768 et portrait 768×1024, préférence du système claire et sombre, gestes au doigt.
À chaque écran : débordement horizontal, cibles d'au moins 44 px, contrôles principaux visibles sans défiler, erreurs de
console et réponses HTTP en erreur, WCAG 2.1 AA, capture `tmp/recette/captures/webkit-*.png` à regarder.

- **Commande unique** (étape obligatoire de la gate finale, sur la tête finale) :

  ```sh
  SEUIL_WEBKIT_IMAGE=seuil-test:webkit bin/webkit-pass          # image déjà construite
  SEUIL_WEBKIT_IMAGE=seuil-test:webkit bin/webkit-pass --build  # construit d'abord l'image depuis seuil-test:local
  ```

  Le journal est écrit dans `tmp/recette/webkit_<sha>.log` (dossier réglable par `SEUIL_WEBKIT_LOG_DIR` ; sha de la tête, tiré de git ;
  `-modifie` si l'arbre a des changements suivis non commités, `-partiel` si des fichiers de spec sont donnés). Code de
  sortie ≠ 0 si un exemple échoue, si l'image manque, ou si WebKit est absent de l'image.
- **Image** : `docker/webkit.Dockerfile` ajoute WebKit (même version de Playwright) à l'image de test désignée par
  `SEUIL_WEBKIT_BASE` (défaut `seuil-test:local`) et la tague `SEUIL_WEBKIT_IMAGE` (défaut `seuil-test:webkit`), jamais un
  tag existant d'une autre image. Le service `webkit` (`compose.webkit.yaml`, profil `webkit`) monte le dépôt comme `web`.
- **Ailleurs (bin/ci, image normale)** : les exemples `:webkit` sont exclus, jamais en silence. La sortie dit
  `*** WebKit absent : passe Safari NON exécutée (N exemples :webkit sautés ; …) ***` ; avec `SEUIL_WEBKIT=1` sans WebKit,
  la suite échoue (`spec/support/webkit_pass.rb`, prouvé par `spec/bin/webkit_pass_spec.rb`).
- **Pilotes** (`spec/support/capybara.rb`) : `:ipad_webkit_landscape`, `:ipad_webkit_portrait` (tactiles, caméra factice
  de WebKit autorisée) et `:webkit_desktop` (1280×800). Outils : `spec/support/webkit_helpers.rb`.
- **Firefox** : la même image porte aussi Firefox ; `bin/webkit-pass` lance en plus
  les exemples `:firefox` (`spec/system/firefox`, pilote `:firefox_desktop` 1280×800) et écrit la version de Firefox dans
  le journal. Sans Firefox dans l'image, ils sont exclus en le disant (`spec/support/firefox_pass.rb`) ; `SEUIL_FIREFOX=1`
  sans Firefox fait échouer la suite.
- **Comparer avec Chromium** : `SEUIL_WEBKIT_PASS_ENGINE=chromium bin/webkit-pass` rejoue la même passe dans Chromium
  (captures `chromium-*.png`) pour dire si un écart est propre à WebKit. `SEUIL_WEBKIT_SOFT=1` relève tous les écarts sans
  s'arrêter (`tmp/webkit-ecarts.txt`), pour un diagnostic seulement.
- **Limites connues** : WebKit de Playwright n'a pas de geste tactile « glisser » ni « maintenir » ; la signature et
  l'appui maintenu sont envoyés en événements de pointeur `pointerType: "touch"` à la cadence d'un doigt. Le dialogue
  d'autorisation de la caméra d'iPadOS et l'impression se vérifient sur la tablette de démonstration.
