# Décisions d'architecture (ADR)

Format MADR court : contexte, décision, conséquences, alternatives écartées. Statut `proposed` jusqu'à
validation écrite d'Axionyx (critère de sortie du lot 0, CDC §11), puis `accepted`. Les lots 1 à 4 ne
remettent pas une ADR en cause sans accord d'Axionyx (CDC §10.2) ; une nouvelle ADR remplace l'ancienne.

| N° | Titre | Statut |
|---|---|---|
| [0001](0001-pile-et-versions.md) | Pile et versions épinglées | proposed |
| [0002](0002-tout-en-docker.md) | Tout en Docker, aucun Ruby sur l'hôte | proposed |
| [0003](0003-multi-tenant.md) | Multi-entités par colonne tenant_id + acts_as_tenant | proposed |
| [0004](0004-identifiants-publics.md) | Identifiants publics UUID v7 | proposed |
| [0005](0005-chiffrement.md) | Chiffrement des champs et des fichiers | proposed |
| [0006](0006-journal-audit.md) | Journal d'audit en ajout seul | proposed |
| [0007](0007-authentification.md) | Authentification LDAP, compte de secours TOTP, annuaires de recette | proposed |
| [0008](0008-autorisation.md) | Autorisation : permissions fines, rôles, Pundit | proposed |
| [0009](0009-quatre-espaces.md) | Quatre espaces, trois applications Vue, CSP | proposed |
| [0010](0010-jeton-kiosque.md) | Jeton d'appareil du kiosque | proposed |
| [0011](0011-adaptateurs.md) | Adaptateurs d'intégration | proposed |
| [0012](0012-solid-sur-mysql.md) | Solid Queue/Cache/Cable sur MySQL, jobs porteurs de l'entité | proposed |
| [0013](0013-front-vue-vite.md) | Front Vue 3 + TypeScript via vite_rails | proposed |
| [0014](0014-i18n.md) | Internationalisation FR/DE/EN | proposed |
| [0015](0015-tests.md) | Stratégie de tests et couverture | proposed |
| [0016](0016-ci.md) | Intégration continue : bin/ci source unique | proposed |
| [0017](0017-journaux.md) | Journaux structurés JSON sans donnée personnelle | proposed |
| [0018](0018-licence-et-gouvernance.md) | Licence AGPL-3.0 et gouvernance du dépôt | accepted (22/10/2026) |
| [0019](0019-liens-signes.md) | Liens signés /visit/:token | proposed |
| [0020](0020-api-et-extension-cloud.md) | API /api/v1 et points d'extension Cloud | proposed |
| [0021](0021-nom-du-produit.md) | Nom du produit « Arc Seuil », identifiants techniques `seuil` | accepted (22/10/2026) |
| [0022](0022-recette-https-local.md) | Recette sur appareil réel : HTTPS local (profil compose `tls`) | proposed (23/10/2026) |
| [0023](0023-plafonds-des-visites.md) | Plafonds des visites : 500 visiteurs, 1 000 participants | accepted (22/10/2026, délégation d'Axionyx) |
| [0024](0024-carnet-lecture-globale-reception.md) | Carnet d'adresses : lecture globale pour la réception seulement | accepted (22/10/2026, délégation d'Axionyx) |
| [0024-avenant](0024-avenant-propose.md) | Avenant : connexion unique et lecture du carnet (risque accepté, alerte quatre yeux) | proposed (14/11/2026, accord écrit d'Axionyx requis) |
| [0025](0025-purge-des-tables-en-ajout-seul.md) | Purge des tables en ajout seul (signatures, journal d'audit) : état de la 1.0 et mécanisme proposé | proposed (02/11/2026, lot 3, Q-L3-10) |
| [0026](0026-sauvegardes-chiffrees.md) | Sauvegardes chiffrées (age), signées, et restauration testée sur installation neuve | proposed (24/10/2026, lot 3) |
| [0027](0027-langage-visuel-bobine.md) | Langage visuel : reprise de bobine (jetons, thèmes clair et sombre, coque) | proposed (02/11/2026) |
| [0028](0028-sms-et-teams.md) | Notifications sortantes vers des tiers : passerelle SMS et Microsoft Teams | proposed (13/11/2026) |
| [0029](0029-double-authentification-comptes-annuaire.md) | Double authentification des comptes de l'annuaire : suspension temporaire, jamais de verrou durable | accepted (27/11/2026, accord écrit d'Axionyx) |
| [0030](0030-contenu-riche.md) | Contenu riche : format unique SeuilDoc, rendu par classes, import PDF dans le navigateur | proposed (02/12/2026, V2 points 15-16) |
