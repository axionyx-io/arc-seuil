# ADR-0017 — Journaux structurés JSON sans donnée personnelle

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §7.6

## Contexte
« Journaux structurés (JSON), sans donnée personnelle en clair. »

## Décision
- En production, le journal Rails est émis en JSON une ligne par événement (`Seuil::JsonLogFormatter`) :
  horodatage UTC, niveau, identifiant de requête (`log_tags`), message ; les objets passés au logger sont
  sérialisés en champs.
- Paramètres filtrés (`filter_parameters`) : mots de passe, jetons, secrets, OTP, e-mails, plus les champs
  personnels (`first_name`, `last_name`, `name`, `phone`, `company`, `purpose`, `code`).
- Règle de code : jamais de nom, d'e-mail ni de contenu de visite dans un message de journal ; on journalise des
  `public_id` et des compteurs. Les actions sensibles vont dans le journal d'audit (ADR-0006), pas dans les logs.
- Sonde `/up` silencieuse.

## Conséquences
Les journaux sont exploitables par un collecteur (JSON) et ne constituent pas un traitement de données
personnelles supplémentaire.

## Alternatives écartées
Lograge (une gem de plus pour un formatteur simple) ; journaux texte.
