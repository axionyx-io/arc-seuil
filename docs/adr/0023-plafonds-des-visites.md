# ADR-0023 — Plafonds des visites : 500 visiteurs, 1 000 participants par visite

Statut : accepted (par délégation d'Axionyx, 22/10/2026) · Date : 2026-10-22 · Exigences : VIS-01, VIS-07,
plan du lot 1 §4.5

## Contexte
La relecture b14 a demandé un plafond sur le nombre de visiteurs et de participants d'une visite, en citant à titre
d'exemple « 50 visiteurs / 1 000 participants ». Le CDC ne fixe aucun nombre ; l'import d'une liste (VIS-07) est déjà
borné à 500 lignes par le plan (§4.5), et un événement (journée portes ouvertes, formation) peut dépasser 50 personnes
nommées.

## Décision
- Une visite compte **au plus 500 visiteurs nommés** (`VisitBooking::MAX_VISITORS` = `VisitorImport::MAX_ROWS`) et
  **au plus 1 000 participants** (`MAX_PARTICIPANTS`) ; au-delà, 422 avec un message par champ.
- La création est tout-ou-rien (une transaction) ; l'import est limité à 10 par heure et par session (Rack::Attack)
  et les requêtes à 6 Mo (`Seuil::BodyLimit`).
- Les visiteurs saisis ou importés sont rapprochés du carnet (même e-mail, sinon même nom et même entreprise) et un
  profil existant n'est que complété : un import répété ne crée pas de doublons.

## Conséquences
- Le chiffre de l'exemple (50) n'est pas retenu ; la décision est tracée au journal du plan (§7).
- Une visite au-delà de 500 personnes nommées se découpe en plusieurs visites, ou s'enregistre comme groupe
  (responsable + nombre de participants, KIO-10).
