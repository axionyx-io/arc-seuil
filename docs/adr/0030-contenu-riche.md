# ADR-0030 — Contenu riche : un format de document unique (SeuilDoc), rendu par classes, import PDF dans le navigateur

- Statut : proposed (02/12/2026, Seuil V2, lot D1/D2)
- Exigences : V2 point 15 (éditeur type Word pour tous les textes personnalisables) et point 16 (import d'un PDF en contenu
  éditable) ; ADM-07, ADM-13, KIO-05, KIO-12, VIS-05, NOT-04, SECU-04
- Décisions d'entrée (02/12) : A1 (e-mails inclus), A3 (import PDF dans chaque éditeur), A4 (aucune
  fonction d'IA, aucun appel externe) ; réponses de l'équipe Qa à Qe (02/12 17h07)
- N'amende aucun ADR existant. La CSP (ADR-0009, ADR-0027) reste inchangée.

## Contexte

Les textes personnalisables sont aujourd'hui du texte brut (confidentialité, consignes, textes du site) ou un Markdown
restreint (règlements, e-mails ; `SafeMarkdown`). Axionyx demande « une espèce de Word intégré » pour tous ces textes, avec
des données insérables, et la reprise d'un PDF mis en page par le marketing. Trois contraintes durcissent le choix :

1. **CSP sans style en ligne** hors développement (`style-src 'self'`) : un éditeur ordinaire écrit `style="color:…"`.
2. **Les signatures de règlement** portent une empreinte du texte signé (`Policy#content_sha256`), en ajout seul.
3. **Installation interne** (Q7) : aucun lien externe, aucun service tiers ; l'édition Community ne doit pas embarquer de
   lourdes dépendances (modèles ML, LibreOffice).

## Décision

1. **Un format unique, SeuilDoc** : document JSON au modèle ProseMirror (`{"type":"doc","content":[…]}`) selon un schéma
   **fermé et versionné** décrit une seule fois dans `config/rich_text_schema.yml`. Ruby le lit ; un JSON dérivé
   (`app/frontend/lib/rich_text_schema.json`) sert l'éditeur ; la fraîcheur du dérivé est vérifiée par la CI.
   Valeurs fermées : couleurs d'une palette (texte lisible sur fond clair, surlignage clair), polices auto-hébergées
   sous licence OFL, crans de taille, largeurs d'image, alignements. Profils : `long` (tout), `short` (texte en ligne,
   liens, couleurs, variables), `email` (long + blocs intelligents).
2. **Rendu serveur par classes seulement.** `RichText::HtmlRenderer` n'écrit jamais d'attribut `style` : chaque valeur
   fermée devient une classe (`rt-c-…`, `rt-f-…`, `rt-s-…`, `rt-al-…`, `rt-w-…`) définie dans
   `app/assets/stylesheets/rich_text.css`, générée depuis le schéma. Les e-mails (hors CSP) reçoivent des styles en ligne
   par `RichText::EmailRenderer` (compatibilité Outlook) ; `TextRenderer` donne la partie texte ; `PrawnRenderer` le PDF.
   Un seul validateur (`RichText::Document.parse`) refuse tout ce qui sort du schéma avant tout enregistrement.
3. **Données insérables** : nœud `variable` (pastille), catalogue fermé par contexte (`config/rich_text_schema.yml`),
   substitution au rendu avec échappement. Dans un règlement, seules les variables fixes (entité, site) sont permises :
   un texte juridique est identique pour tous les signataires (Qb).
4. **Images** : table `rich_text_assets` (entité, `public_id`, image réencodée, `sha256`). Le document ne porte que
   `public_id` et `sha256` ; le rendu web les inclut en `data:` (permis par `img-src`), l'e-mail en pièce jointe `cid:`,
   le PDF en octets. Aucune route publique de lecture, aucun lien externe.
5. **Règlements signés** : une version déjà signée n'est jamais réécrite. Son format reste `markdown` et son empreinte v1
   inchangée ; elle s'affiche par conversion déterministe à la lecture. Une version créée au format `rt1` a une empreinte
   v2 : `SHA256(JSON.generate([kind, version, title, doc_canonique, validity_days, "rt1"]))`, le document canonique
   portant le `sha256` de chaque image. `Signature#intact?` choisit la formule selon le format de la version.
6. **Éditeur** : Tiptap v3, paquets sous licence MIT uniquement (aucun paquet « Pro »), chargé seulement par les routes
   paresseuses du back-office ; les extensions de marque sont réécrites pour produire des classes. Le bundle du kiosque
   ne reçoit aucun code d'éditeur.
7. **Import PDF dans le navigateur** : `pdfjs-dist` (Apache-2.0, `isEvalSupported:false`) dans un Web Worker dédié
   reconstruit titres, colonnes, listes, tableaux, couleurs et images, et produit un SeuilDoc. **Le serveur ne lit jamais
   le PDF** : il reçoit le document (validé par le schéma) et les images (`UploadCheck`, `ImageBudget`). Un PDF sans
   couche texte (numérisé) est refusé avec une phrase claire (pas d'OCR, Qd). Un convertisseur serveur (Docling) reste
   un adaptateur futur `document_import`, désactivé par défaut.
8. **Aucune fonction d'IA** dans le produit (A4).

## Conséquences

- Une seule grammaire pour le kiosque, la page visiteur, le back-office, l'e-mail et le PDF : le rendu identique (E5)
  se vérifie par une spec qui compare texte et structure des quatre sorties.
- Pas de couleur libre : la palette garantit le contraste (AA) et la CSP ; c'est un choix de l'équipe de développement (Qa).
- `SafeMarkdown` reste pour lire les anciennes versions et convertir les textes existants ; il n'est plus un format
  d'écriture.
- Nouvelles dépendances front sous MIT/Apache-2.0/OFL ; un contrôle de licences (liste blanche) est ajouté à `bin/ci`.
- Les specs qui figent l'ancien format (Markdown des règlements et des e-mails) sont mises à jour dans le même lot.

## Alternatives écartées

- **Markdown enrichi ou HTML libre assaini** : pas de garantie de structure, styles en ligne inévitables, rendu PDF
  incertain.
- **CKEditor 5 / TinyMCE** : import Word/PDF et pagination réservés aux offres payantes ; intégration Vue moins directe.
- **Lexical** : excellent, mais pas de liaison Vue officielle et format moins répandu pour un rendu serveur.
- **Conversion PDF côté serveur (poppler, Docling, LibreOffice)** : nouvelle surface d'attaque sur des fichiers hostiles,
  paquets lourds dans l'image Community ; Docling garde sa place comme adaptateur optionnel.
- **Assouplir la CSP (`'unsafe-inline'` pour les styles)** : refusé, contraire à ADR-0009.
