# ADR-0024 — Avenant proposé : connexion unique et lecture du carnet

Statut : proposed (14/11/2026, **accord écrit d'Axionyx requis**, règle 5 ; [ADR-0024](0024-carnet-lecture-globale-reception.md)
reste inchangé jusqu'à cet accord) · Exigences : INT-09, SECU-10, VIS-10

- Constat (seuil-secu10, LOW de conception) : l'administrateur n'a pas `visitors.read_all`, mais qui règle le
  fournisseur d'identité de l'entité (INT-09, toutes les permissions sauf celle-ci) pourrait se faire authentifier sous
  le login d'une réceptionniste et lire les carnets. Garde existante : domaine prouvé par DNS ou par l'opérateur du
  serveur, compte SSO jamais rattaché à un compte existant.
- Proposition (décision de l'équipe de développement du 14/11, à confirmer par Axionyx) : **risque accepté et nommé**, aucune permission
  changée ; détection a posteriori : tout changement du fournisseur ou d'un domaine est journalisé et annoncé par e-mail à
  tous les autres administrateurs actifs de l'entité (`SsoChangeAlert`, [guide d'administration](../administration.md)). Question ouverte pour
  Axionyx : exiger une confirmation hors application (second administrateur ou Axionyx) avant l'activation.
