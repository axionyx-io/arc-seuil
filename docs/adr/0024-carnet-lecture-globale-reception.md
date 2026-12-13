# ADR-0024 — Carnet d'adresses : lecture globale pour la réception seulement

Statut : accepted (par délégation d'Axionyx, PC3 du 22/10/2026) · Date : 2026-10-22 · Exigences : VIS-10,
CDC §4.1, plan du lot 1 §1.2 et §7 (branche 20)

## Contexte
Le CDC (VIS-10) dit : « Carnet d'adresses : personnel pour l'hôte, global en lecture pour la réception ». Le plan et
la branche 20 ouvraient la lecture de tout le carnet à `visits.read_all`, que portent aussi l'administrateur (tous
les droits) et la sécurité : ces deux rôles lisaient les carnets personnels des hôtes (e-mail, téléphone,
entreprise). Le point de contrôle 3 a demandé de suivre le texte du CDC.

## Décision
- Nouvelle permission fine **`visitors.read_all`** (« carnet global en lecture ») : tout le carnet, carnets
  personnels des hôtes compris. Elle est donnée au seul rôle intégré **Réceptionniste** ; l'administrateur reçoit
  toutes les permissions **sauf** celle-ci (il peut l'accorder par un rôle personnalisé, action journalisée).
- `visits.create_any` sans `visitors.read_all` (administrateur) : carnet partagé de l'entité et son propre carnet.
- `visits.create_own` (hôte) : son seul carnet personnel.
- `visits.read_all` seule (sécurité) : aucun accès au carnet ; le registre des visites reste lisible.
- Modification : le carnet partagé par qui pré-enregistre pour tout hôte, un carnet personnel par son hôte.

## Conséquences
- `VisitorPolicy::Scope` et la matrice des droits (`spec/policies/matrix_spec.rb`) suivent ce tableau ; le lien
  « Carnet d'adresses » n'est plus affiché à la sécurité.
- La lecture du carnet est limitée en débit (60 requêtes par minute et par session) et les critères de recherche
  bornés à 120 caractères.
