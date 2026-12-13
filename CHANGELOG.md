# Changelog

Toutes les évolutions notables sont consignées ici. Le format suit [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) et le versionnage [SemVer](https://semver.org/lang/fr/).

## [Non publié] — V2

Version 2 d'Arc Seuil : les dix-huit demandes issues de l'usage de la 1.0 (voir le README), puis l'installation par
l'assistant web.

### Ajouté

- « Je suis déjà venu·e », point 2 (V2-2, KIO-04, KIO-05, VIS-10, RGPD-04, SEC-04) : après l'e-mail, la tablette montre
  directement la fiche de la personne (plusieurs personnes à cette adresse : « touchez votre nom » d'abord ; champs
  standard visibles dans au moins un type ; e-mail et téléphone masqués) ; ce qu'elle y change vaut pour CE passage
  (`check_ins.declared_*`) et devient une **proposition** à l'accueil, jamais une écriture de la borne sur la fiche.
  Nouvel écran « Corrections du visiteur » (`/app/visitor_corrections`, ouvert à qui lit le carnet, appliqué par qui
  peut modifier la fiche) : chaque ligne dit si elle s'applique (sinon pourquoi : autre fiche, téléphone non autorisé) ;
  « Appliquer » écrit les seuls champs applicables et le dit, « Ignorer » clôt ; journal `visitor.correction_applied`,
  `visitor.correction_ignored`, `kiosk.visitor_correction_proposed`. Champ **Fonction** (`visitors.job_title`, masqué
  par défaut). Table `visitor_corrections` (champs chiffrés, entité, export RGPD de la personne).

### Changé (comportement)

- Fiche du « déjà venu » (point 2) : une personne qui tape prénom ET nom différents de la fiche montrée est une autre
  personne. La tablette oublie la fiche, vide les valeurs reprises non touchées, dit « Complétez vos informations » et
  renvoie avec le jeton et `new_person` : la fiche montrée reste contrôlée mais ne dispense plus de rien (règlements,
  consignes), rien n'est proposé ni écrit sur elle, et le passage se fait sous l'identité tapée. Un seul nom changé :
  même personne. La borne n'écrit jamais une fiche existante, pas même pour compléter un champ vide.
- Parcours du kiosque, point 14 (ADR-0032 proposée ; KIO-05, Q3 point 2, décision d'Axionyx) : un document à signer est
  désormais exigé d'un visiteur **reconnu** (nom et e-mail, ou jeton d'arrivée) dès qu'il est dû (jamais signé,
  signé puis modifié, ou signature expirée), même quand le parcours ou une règle « sauter le règlement si » du type
  l'évite. En 1.0, une telle règle dispensait aussi ce visiteur ; c'est vrai même pour un type jamais modifié
  (spec `journey_facts_spec.rb`, « type jamais modifié »). Un visiteur inconnu suit toujours le chemin dessiné.
- La tablette ne montre à signer que les documents que l'arrivée exige et enregistre (étapes « règlement » du
  chemin et documents dus) ; `/kiosk/policies` demande le type du visiteur.
- « Déjà venu » (point 14 avec le lot A ; décisions du 02/12, 22h00 point 4 et 22h54) : seul le jeton
  « returning » émis par le serveur après l'e-mail et « Est-ce bien vous ? » le prouve, à la tablette seulement. Un nom et
  un e-mail tapés, un passage passé ou un jeton d'invitation n'en font plus un « déjà venu » (un jeton d'invitation garde
  sa dispense de signature) ; depuis le téléphone, jamais.
- Tablettes d'avant la V2 : `flow` et `flow_rules` de `/kiosk/state` sont tirés du parcours publié (étapes, sans
  règle), plus des colonnes du type (décision du 03/12, 00h38) ; la tablette applique le parcours complet à son
  rechargement.

### Sécurité

- Point 2 : la fiche montrée par le jeton « returning » est contrôlée par la liste de surveillance même quand le passage
  se fait sous une autre identité (`watchlist_alerts.matched_on` = `card`) ; le refus du jeton (`identity_mismatch`)
  est journalisé une fois, avec l'arrivée enregistrée ; réponse de la borne identique avec ou sans correspondance.
- Téléphone du visiteur (KIO-14 ; garde du 27/11, MEDIUM 2) : la recherche par nom (`/kiosk/expected`) y est fermée,
  et le serveur n'y accorde plus aucune dispense de signature, sauf sur un jeton d'invitation émis par lui (QR ou lien
  de la pré-annonce, origine « invitation » scellée dans le jeton) ; nom ou e-mail tapés, jeton de recherche par nom ou
  jeton émis avant : aucune dispense. À la tablette, rien ne change.
- Transitoire : un QR d'invitation envoyé avant la V2 (sans origine) ne dispense plus de signer depuis le téléphone ; le
  visiteur y signe sans être bloqué ; à la tablette, rien ne change.

## [Non publié] — lot 4 (17 au 28/11/2026, en attente de G5 et de recette Axionyx)

Audit neutre du 26/11, refonte visuelle du 27/11, lots B et C de corrections du 28/11 (chaque défaut
avec sa spec rouge puis verte).

- Démonstration : plus aucune remise à neuf automatique ; passage horaire `seuil:showcase` qui ne touche jamais ce
  qu'un utilisateur a créé ou modifié ; jeu de démonstration gelé, recalé par morceaux à la restauration
  (`seuil:demo:recaler`), invitations, rappels et Wi-Fi réémis dans la boîte interne ; entités créées sous des noms
  neutres ; SMS de démonstration remis par e-mail (gabarit fixe vers l'extérieur) et e-mails gardés chiffrés,
  lisibles dans « Envois » (démonstration seulement, addenda ADR-0028 proposés).
- Sécurité et authentification : enrôlement 2FA imposé ferme toutes les sessions de l'administrateur non enrôlé ;
  vérification du code, du verrou et du compteur d'échecs sous un verrou de ligne ; révocation d'une borne qui
  annule son code d'activation ; refus d'aperçu de borne et lectures inter-entités en direct dédoublonnés au journal ;
  clé de la copie d'urgence hors ligne non exportable ; rapports CSP identiques dédoublonnés ; recherche d'hôte à la
  borne par POST.
- Rôles et annuaire : groupes nommés (casse d'origine) et choix parmi les groupes connus de l'entité seulement ;
  rôle d'approbation sans membre joignable signalé ; messages de validation traduits pour chaque attribut.
- Back-office : retour d'action à côté du bouton ; listes en direct périmées affichées et datées ; « Réponse non
  reçue » et « Réessayer » sur toute lecture qui échoue ; rejeu automatique des lectures perdues (liste prouvée) ;
  dates en fuseau de l'entité (en-GB pour l'anglais) ; libellés du journal et de son export CSV ; règlements groupés
  par version ; libellés des champs personnalisés modifiables ; vérification de la signature des webhooks ; mode
  sombre appliqué avant l'affichage ; identifiants internes sous « Avancé » ; pages 406 et 410 avec lien de retour ;
  cibles de 44 px sur tablette et pointeur tactile ; nom de l'entité relu en direct dans toutes les sessions.
- Borne : lisible sans défiler sur iPad en paysage et en portrait (bandeau compris) ; textes propres à la borne pour
  tout refus ; consigne de badge seulement si un badge est prévu ; refus du code d'activation expliqués ; clavier
  virtuel qui ne couvre plus le premier résultat ; SMS d'exercice qui le disent.
- Visites : lien du visiteur copiable depuis la fiche sans casser celui de l'invitation ; recherche du carnet par début
  de mot (jetons chiffrés, remplissage automatique) ; objets d'e-mail inclusifs.
- Exploitation et performance : MySQL en durabilité complète par défaut (surcouche propre à la démo) ; cause des
  écritures lentes mesurée (disque) ; robots dans leur propre réseau ; passe Safari (WebKit) obligatoire à la gate
  finale (`bin/webkit-pass`).

## [1.0.0-rc.1] — 2026-11-12 — Lot 3, sécurité, statistiques, exploitation (non publié, en attente de recette Axionyx)

Périmètre CDC §11.1 : ADM-09 à 13, SEC-01 à 03, STA-01 à 03, VIS-11 et 12, RGPD-01 à 06, SECU-01 à 10, PERF-01 à 06,
DISP-01 à 06 et la liste finale de la version 1.0. Recette
des 93 exigences des lots 1 à 3 : 89 prouvées, 4 justifiées.
**Critère de sortie « test d'intrusion sans faille critique » ouvert** : test externe à commander (SECU-10).

- Administration : rôles personnalisés sans élévation, attribution par personne ou par groupe de l'annuaire, jamais
  d'entité sans administrateur (ADM-09) ; journal d'audit filtrable, export CSV et vérification de la chaîne
  (ADM-10) ; enregistrement et suivi des tablettes, alerte de kiosque muet (ADM-11) ; durées de conservation et purge
  nocturne avec aperçu (ADM-12, RGPD-01, RGPD-02) ; objet, introduction, conclusion et pièces jointes de chaque
  e-mail, par langue (ADM-13) ; écran des jetons d'API (identifiant public, montré une fois).
- Sécurité : liste de surveillance par entité, revue annuelle, chaque lecture journalisée (SEC-01, SEC-03) ;
  contrôle discret à chaque pré-annonce et arrivée, correspondance stricte ou approchante, alerte à la sécurité seule,
  rien de visible pour le visiteur (SEC-02).
- Visites : tâches de l'intervenant confirmées au kiosque, par lien ou au poste (VIS-11) ; public visé des annonces
  intranet, noms seulement sur option (VIS-12).
- Données personnelles : export JSON et PDF et effacement d'une personne (RGPD-04) ; minimisation par type
  (RGPD-05).
- Statistiques sans donnée personnelle, survivant aux purges : tuiles, taux, visites par jour, ventilations,
  périodes 7 j, 30 j, 6 mois ou choisie, export CSV (STA-01 à 03).
- Exploitation : sauvegarde chiffrée et signée, restauration contrôlée et `bin/restore-check` (DISP-05, ADR-0026) ;
  sonde des files `/up/jobs` (DISP-06) ; registre papier vierge et procédure de secours (DISP-04).
- Sécurité de la plateforme : CSP sans script ni style en ligne, en-têtes complets jusqu'aux fichiers publics,
  analyse ZAP sans alerte haute ni moyenne ; chaîne d'audit tenue sous concurrence (défaut du lot 0 corrigé,
  SECU-06) ; jetons d'API par identifiant public.
- Performance : 20 tablettes et 4 iPad émulés sur deux entités, et 100 000 visites par entité, sous les seuils du CDC
  (PERF-01 à 05, mesures dans la recette).
- Interface (ADR-0027, langage visuel de bobine) : thèmes clair et sombre, coque, icônes, kiosque et lien visiteur aux
  couleurs de l'entité ; aide « ? » sur chaque écran ; premiers pas guidés selon le rôle ; WCAG 2.1 AA contrôlé par
  axe-core, au clavier et par calcul des contrastes ; zoom permis au kiosque.
- Migration et documentation : import du carnet d'adresses et des règlements Markdown, guide de migration SaaS ;
  guides d'exploitation, d'administration et de l'API ; README.
- Recette : parcours humains de bout en bout pour les 66 exigences vécues à l'écran ou par e-mail ; quatre trous de
  fonction trouvés et corrigés.
- Dépendances : `rack` 3.2.8 et `addressable` 2.9.2 (avis publiés après le 24/10) ; `loofah` 2.25.3, `nokogiri`
  1.19.6, `rails-html-sanitizer` 1.7.2 (avis du 02/11) ; Rails 8.1.4.1 (avis du 11/11, dont 1 critique dans Active
  Storage).
- Données personnelles : l'image de la signature manuscrite est effacée avec les données du visiteur, à la purge comme
  à l'effacement RGPD-04 ; la preuve reste (date, version, empreinte du texte signé) (ADR-0025 B1).
- Revue indépendante de la démonstration du 12/11 :
  - départ automatique du soir à l'heure réglée du site, avec rapport à la réception et marqueur au registre (REC-08) ;
  - statut « absent » en fin de journée du site. **Au premier passage de la tâche `NoShowJob` après la mise à jour,
    toutes les visites passées encore « attendues » deviennent « absentes » et les statistiques des journées
    concernées sont recalculées** (REC-01, STA-01) ;
  - identifiant Wi-Fi invité par visite avec le contrôleur UniFi (bon d'accès, contrat à vérifier) ; la phrase du jour
    reste le défaut et s'affiche « sans système relié » (INT-04) ;
  - page lisible au 6e essai de connexion ; « Fiche introuvable » ; refus net (403) et écran « non accessible » hors
    du rôle ; l'écran Urgence ouvre le site de l'évacuation en cours ou le site par défaut ; accueil de l'hôte avec ses
    visites ; lecteur QR de la borne sans style en ligne (CSP) ; copie hors ligne de la liste d'urgence tracée à part
    dans le journal, masquée par défaut.
- Démonstration : instance de présentation (`bin/rails seuil:showcase`, sociétés fictives, réservée à
  `SEUIL_SHOWCASE=1`) ; couverture des 124 exigences du CDC, parcours de preuve et guide du présentateur.

## [0.3.0] — 2026-10-23 — Lot 2, accueil, urgence, intégrations (non publié, en attente de recette Axionyx)

Périmètre CDC §11.1 : REC-01 à 07, URG-01 à 05, INT-01 à 07, NOT-03 et 04 (21 exigences Must). **Critère de sortie
« badge Exos émis et désactivé en recette » non prouvé : à prouver chez le client** (pas d'Exos de recette, contrat
d'API supposé, `config/exos_contract.yml`).

- Accueil (REC-01 à 04) : registre du site, partagé entre entités seulement si chacune l'active ; « Sur site » en
  temps réel (Action Cable sur Solid Cable, repli en interrogation toutes les 5 s, canaux isolés et revérifiés) ;
  exports PDF et CSV ; poste d'accueil (arrivée, sans rendez-vous, départ, règlement signé sur tablette ou sur
  papier) aux mêmes effets que le kiosque.
- Badges (REC-05, REC-06, INT-02) : cycle de vie avec file de reprise et alerte de retrait ; connecteur dormakaba Exos
  sur contrat supposé et simulateur, jamais présenté comme « connecté ».
- Étiquettes (REC-07, INT-06) : PDF au format du site avec QR de sortie (ferme l'écart KIO-07), impression par le
  navigateur ou AirPrint.
- Wi-Fi invité (INT-04, NOT-03) : phrase du jour par site, générée par Arc Seuil puis activée, e-mail avec QR `WIFI:`
  ou affichage à l'écran (ferme l'écart KIO-06).
- Urgence (URG-01 à 05) : liste d'urgence du site entier pendant une évacuation, déclenchement par un appui maintenu,
  mode exercice, chronomètre, appel nominal sur smartphone synchronisé entre points de rassemblement ; PDF servi sans
  aucun adaptateur ; copie hors ligne chiffrée sur le poste d'accueil, liée à la session (8 h au plus).
- Intégrations : synchronisation horaire de l'annuaire avec désactivation des comptes sortis et garde-fou des 20 %
  (INT-01) ; Microsoft 365 par Graph et écran « Envois » (INT-03) ; annonces intranet par flux JSON/RSS et webhook
  signé (INT-05) ; conformité RFC 5545 des `.ics` (INT-07).
- E-mails : NOT-04 contrôlé sur tout gabarit déclaré.
- Sécurité : quatre G5 corrigées (points de contrôle 1, 2 et 3 et leurs contrôles) ; images Ruby 3.4.11 et Node
  22.23.4 épinglées ; crass 1.0.8 (GHSA-pq4g-8rxf-4g29).
- Documentation : guides de la sécurité (nouveau), de la réception et de l'hôte ; installation (Exos, Wi-Fi,
  impression, Microsoft 365, intranet, copie hors ligne).

## [0.2.0] — 2026-10-23 — Lot 1, kiosque et visites (non publié, en attente de recette Axionyx)

Périmètre CDC §11.1 : ADM-01 à 08, KIO-01 à 10 et 15, VIS-01 à 10, NOT-01 et 02 (31 exigences Must). 

- Paramétrage (ADM-01 à 08) : entité, sites et site partagé, hôtes disponibles, fuseau, plans d'accès et de parking ;
  types de visiteurs et parcours, champs de formulaire ; thème du kiosque (logo et fond chiffrés, SVG assaini,
  contraste AA) ; règlements versionnés (Markdown assaini, PDF par langue, documentation sécurité) ; aperçu du
  parcours sans écriture.
- Kiosque (KIO-01 à 10, 15) : accueil aux couleurs de l'entité et choix de l'entité sur un accueil partagé, FR/DE/EN ;
  arrivée pré-annoncée par QR ou recherche masquée ; arrivée sans rendez-vous avec recherche d'hôte ; règlement signé
  au doigt (signatures chiffrées, en ajout seul) ; récapitulatif, hôte prévenu, QR de sortie ; départ ; groupes ;
  effacement après 60 s ; service worker et écran hors ligne ; premier affichage < 2 s et transitions < 300 ms.
- Visites (VIS-01 à 10) : pré-enregistrement par la réception ou l'hôte, invitation (QR, `.ics`, plans, règlement
  selon le type), signature à l'avance par lien, visites récurrentes, import CSV/XLSX contrôlé, modification et
  annulation (e-mails, `.ics` mis à jour, lien d'annulation), « Mes visites », carnet d'adresses.
- Notifications (NOT-01, 02) : e-mail à l'hôte à l'arrivée, confirmation au visiteur, file `notifications` avec
  quota quotidien ; contenu minimal (NOT-04 anticipé) et non-fuite entre entités vérifiés.
- Sécurité : tests négatifs (QR forgés, expirés, d'une autre entité, finalité croisée ; jeton d'aperçu ; kiosque
  révoqué sur toutes les routes), limites de débit, `no-store`, plafond de taille des requêtes (6 Mo).
- Décisions : ADR-0023 (plafonds des visites) et ADR-0024 (carnet en lecture globale pour la réception) acceptées par
  par délégation d'Axionyx ; ADR-0022 (HTTPS local de recette, profil compose `tls`) proposée.
- Dépendances : `qr-scanner`, `signature_pad` (front) ; gem `roo` 3.0 avec `rubyzip` ≥ 3.4 (CVE-2026-85396).
- Recette : parcours complet en émulation iPad (paysage et portrait, FR/DE/EN, gestes tactiles), seeds de
  démonstration, guides de la réception et de l'hôte (`docs/utilisateur/`), profil `tls` pour l'iPad réel.

## [0.1.0] — 2026-10-22 — Lot 0, fondations (non publié, en attente de recette Axionyx)

Aucune fonctionnalité métier (lots 1-4) ; les fondations décrites au CDC §10.1 :

- Squelette Rails 8.1.4 + MySQL 8.4 + Vue 3/Vite, Docker Compose, `bin/setup` en une commande (ADR-0001, 0002).
- Multi-entités `tenant_id` + acts_as_tenant, suite d'isolation avec méta-tests et parcours de toutes les routes (ADR-0003).
- Authentification LDAP/AD, rôles par groupe, compte de secours TOTP, Rack::Attack ; annuaires de recette OpenLDAP et Samba AD (ADR-0007).
- Espaces `/kiosk`, `/app`, `/api/v1`, `/visit/:token`, jeton d'appareil, CSP stricte (ADR-0009, 0010, 0019, 0020).
- Modèle de données complet (31 tables), chiffrement des champs et des fichiers, journal d'audit en ajout seul chaîné (ADR-0004, 0005, 0006).
- Adaptateurs annuaire, contrôle d'accès, Wi-Fi, impression, SMS, messagerie, intranet avec factices et contrats (ADR-0011).
- Internationalisation FR/DE/EN Rails et Vue (ADR-0014) ; CI `bin/ci` 15 étapes dont bases et fumée en development (ADR-0016) ; journaux JSON (ADR-0017).
- Guide de développement, 21 ADR, documentation d'architecture, d'installation et de recette.
- Licence AGPL-3.0 validée par Axionyx le 22/10/2026 (ADR-0018 `accepted`) ; dépôt public reporté par décision Axionyx.
- Corrections de la recette indépendante du 22/10 : `bin/setup` rejouable (pid périmé), rattachement des utilisateurs d'annuaire par GUID (`user.relinked`) et rôles conservés lors d'un changement de DN, message « Ce compte est désactivé » (`AccountDisabled`), Chromium dans l'image `dev` (specs système exécutées depuis `web`), `bin/recette-ad` indépendant du nom de projet compose, secrets générés avec 3 classes de caractères (Samba AD) ; Solid Cache sur son schéma en development (`cache.yml`) et contrôle de fumée `seuil:smoke` dans `bin/ci`.
- Recette v2 (22/10) : compte MySQL applicatif sans droit DDL et compte de migration distinct (TRUNCATE/DROP du journal refusés), ancre `audit_anchors` + `seuil:audit:verify` qui signale une chaîne tronquée, triggers recréés sous le compte de migration et dump sans DEFINER ; verrou de connexion remis à zéro après succès ; `bin/recette-ad apply` idempotent ; spec LDAP par saveur (OpenLDAP ou Samba AD).
- Recette v3 (22/10, lot 0 accepté) : clé `OPENLDAP_BIND_PASSWORD` propre à l'OpenLDAP de la CI (`bin/recette-ad apply` ne la touche pas), tâche `seuil:recette:unlock` (lever le verrou sans TRUNCATE), recette Active Directory : les échecs `directory_unavailable` comptent dans le verrou.
- Nom du produit « Arc Seuil » (décision Axionyx du 22/10/2026) dans tous les noms affichés ; identifiants techniques `seuil` conservés (ADR-0021).
