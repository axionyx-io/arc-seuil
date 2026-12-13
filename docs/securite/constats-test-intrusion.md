# Constats du test d'intrusion (SECU-10) : registre et suite donnée

Registre prévu par `docs/securite/test-intrusion.md` (« Après le rapport : traitement des constats »). Il est vide tant
que le rapport du prestataire n'est pas reçu : **SECU-10 reste ouvert** et n'est jamais présenté comme tenu sans ce
rapport. Le rapport lui-même est versé à côté de ce fichier (`docs/securite/rapport-test-intrusion-<date>.pdf`), après
relecture : aucun secret de la remise (comptes, jetons, liens) ne doit y figurer, sinon il est versé expurgé.

## Campagne

| Champ | Valeur |
|---|---|
| Prestataire | à commander par Axionyx (Q-L3-12) |
| Version testée (SHA, `/data/seuil-pentest/REF`) | — |
| Fenêtre de test | — |
| Remise transmise (empreinte de `REMISE.md.age`) | — |
| Rapport reçu le | — |
| Fin de campagne (`pentest.sh fin`) | — |

## Constats

Un constat = une ligne, traitée de la gravité la plus haute à la plus basse. Branche `fix/pentest-<numéro>` partie de
la base de l'intégration ; spec qui rejoue l'attaque décrite et échoue avant la correction (contrôle négatif), puis la
correction ; revue finale avant fusion ; contre-test par le prestataire. Relecture humaine (règle 5) dès qu'un constat
touche l'authentification, les rôles, l'isolation, le chiffrement ou la liste de surveillance.

| N° | Titre | CVSS (score, vecteur) | Gravité | Surface | Branche | Spec de non-régression | G5 | Contre-test (date, résultat) | État |
|---|---|---|---|---|---|---|---|---|---|
| — | aucun constat reçu | — | — | — | — | — | — | — | — |

États : ouvert · corrigé (fusionné, contre-test attendu) · fermé (contre-test réussi) · accepté (risque accepté par
écrit par Axionyx, avec la raison) · contesté (faux positif, preuve jointe).

## Critère de sortie

SECU-10 est tenu quand aucun constat **critique** ni **haut** n'est ouvert ou corrigé sans contre-test, et que chaque
constat moyen ou bas a un état autre qu'« ouvert » ou une échéance écrite. La traçabilité du lot
(tableau de traçabilité de la recette) passe alors SECU-10 de « réel en attente » à « prouvé », avec ce registre comme
preuve.

## Constats du développement avant la campagne (pour mémoire)

Trouvés en montant le kit, corrigés avant la remise (détail dans `docs/securite/test-intrusion.md`) :

| Constat | Gravité estimée | Correction | Preuve |
|---|---|---|---|
| `GET /app/kiosks` sans vérification d'autorisation (liste et noms des sites de l'entité à tout rôle) | basse | `efbfec4` : 403 hors `settings.manage` | `spec/security/route_matrix_spec.rb` |
| Jeton d'API dans un journal ZAP (option `-z` coupée à l'espace), bloqué avant versement | basse (outillage) | `6065685` : remplaceur par fichier temporaire | contrôle anti-fuite de `pentest.sh zap` |
