# ADR-0027 — Langage visuel : reprise de bobine (jetons, thèmes clair et sombre, coque)

- Statut : proposed (02/11/2026 ; amendement du 27/11/2026, bouton principal, en fin de document ; décision d'Axionyx, GO du plan le 02/11 07h45 ; validation
  visuelle sur captures en cours)
- Exigences : CDC §7.5 (WCAG 2.1 AA, iPad ≥ 44 px et ≥ 18 px au kiosque, back-office responsive FR/DE/EN), ADM-03,
  ADM-06, KIO-01 (couleurs, logo et fond de chaque entité au kiosque)

## Contexte

Axionyx a demandé de penser l'interface d'Arc Seuil comme celle de bobine (application d'Axionyx) : thèmes clair et
sombre, coque, icônes, aide contextuelle, premier usage, contrastes testés. Le CDC de Seuil n'impose **aucune charte
produit** : il demande seulement les couleurs et le logo de chaque entité au kiosque et le contraste WCAG 2.1 AA.

## Décision

1. **Visuel de bobine repris tel quel** : jetons de couleur (fond, surfaces, ardoise, accent gris-bleu, couleurs
   d'état vert, ambre et rouge et leurs variantes « encre » et « plein »), police Roboto Condensed (licence SIL Open
   Font License 1.1, compatible avec l'AGPL, auto-hébergée : `@fontsource/roboto-condensed` 5.3.0, CSP `font-src
   'self'`). La coque reprend la barre du haut, le menu latéral groupé, les onglets et la feuille « Plus » sur
   téléphone ; les icônes au trait sont reprises de bobine et complétées. Aucun nom de client de bobine n'apparaît.
2. **Thème** : préférence du système par défaut ; dans le back-office et sur le lien visiteur, une bascule
   soleil/lune retient le choix (`localStorage`, réglage de présentation, aucune donnée personnelle), posé sur
   `html[data-theme]` avant l'affichage par un script court autorisé par le nonce de la CSP.
3. **Kiosque** : pas de bascule (une tablette en libre-service ne retient rien dans le navigateur, règle du lot 1) ;
   il suit le réglage de la tablette ; la couleur de l'**entité** remplace l'accent de bobine (ADM-06 prime).
4. **États** : couleur ET icône ET libellé, jamais la couleur seule (WCAG 1.4.1).
5. **Contrastes** : test calculé (`app/frontend/lib/contrast.spec.ts`) sur chaque paire de jetons employée pour du
   texte (≥ 4,5:1) et pour les éléments d'interface (≥ 3:1), dans les deux thèmes ; le thème sombre est identique,
   qu'il soit choisi ou demandé par le système.
6. **Écart assumé à bobine : capitales** réservées aux étiquettes (nom du produit, groupes du menu, en-têtes de
   colonnes, libellés des chiffres). Titres, boutons, liens et noms gardent leur casse : ils portent des données
   saisies (noms, versions), Seuil est en trois langues (l'allemand perd l'information des majuscules), et les tests
   comme les lecteurs d'écran lisent ainsi le texte affiché.

## Mise en œuvre par étapes

- Étape 2 (faite) : jetons et coque du back-office (`app/assets/stylesheets/backoffice.css`, portée `body.app`),
  accueil (chiffres du jour, prochaines arrivées, actions) et registre.
- Étape 3, après validation des captures par Axionyx : autres écrans du back-office, kiosque et lien visiteur dans le
  même langage, aide contextuelle « ? », premier usage guidé.

## Conséquences

- Les captures avant/après (`spec/system/ui_captures_spec.rb`, iPad paysage et téléphone, clair et sombre, données
  de démonstration aux noms longs) servent à la validation visuelle et à la recette.
- Une police et des jetons en plus : bundle du kiosque toujours sous son budget (PERF-02, contrôlé par `bin/ci`).

## Amendement du 27/11/2026 — bouton principal franc (refonte visuelle)

- Décision : le 27/11/2026 à 22h31, sur délégation écrite d'Axionyx du 27/11 à 20h56 (« Je te laisse revoir
  graphiquement l'entièreté du site ») et son exigence de 21h11 (« je veux un logiciel qui donne envie »).
- Le **bouton principal** (action principale d'un écran ou d'un formulaire) ne prend plus l'accent ardoise de bobine
  mais un jeton dédié `--cta`, identique partout (back-office, connexion et second facteur, activation de la tablette,
  pages d'erreur) : clair `#1A56A0` (texte blanc, 7,3:1), sombre `#7DB7F0` (texte encre `#0E1217`, 8,9:1), survol plus
  sombre ou plus clair. Contrastes calculés par `app/frontend/lib/contrast.spec.ts` (texte ≥ 4,5:1, bouton ≥ 3:1 sur les
  surfaces, dans les deux thèmes).
- Inchangé : l'accent ardoise reste pour la coque (menu, onglets, contours), les boutons secondaires restent « ghost »,
  le danger reste rouge, et le **kiosque garde la couleur de l'entité** (ADM-06 prime) ; seule la carte d'activation
  de la tablette, page d'installation, prend le bouton principal.
- Raison : sur la démo, le bouton « Continuer » gris ardoise (gris clair sur texte foncé en sombre) n'engageait pas ;
  la relecture du 27/11 à 22h02 a demandé un bouton principal franc et identique partout.
- Preuve : `contrast.spec.ts` rouge (8 échecs, jetons absents) puis vert 73/73 ; planche avant/après du 27/11.
