# Politique de sécurité

## Signaler une vulnérabilité

Écrivez à **contact@axionyx.io** (ou ouvrez un avis de sécurité privé sur le dépôt GitHub). Ne publiez pas de détail exploitable dans une issue publique. Nous accusons réception sous 3 jours ouvrés et communiquons un calendrier de correction.

## Versions supportées

Les correctifs de sécurité sont publiés pour la dernière version mineure de chaque branche majeure supportée (voir `CHANGELOG.md`).

## Mesures intégrées

- Données personnelles chiffrées au repos (chiffrement Active Record, fichiers chiffrés).
- HTTPS obligatoire, HSTS, CSP stricte, cookies `Secure` et `HttpOnly`.
- Isolation stricte des entités, vérifiée par une suite de tests dédiée.
- Journal d'audit en ajout seul : triggers MySQL contre UPDATE/DELETE, chaîne d'empreintes par entité, ancre hors table
  qui révèle une table vidée, compte MySQL applicatif sans droit DDL (ni TRUNCATE ni DROP), migrations sous un compte distinct.
- Limitation de débit (Rack::Attack), analyse statique (Brakeman), audit des dépendances à chaque build.
