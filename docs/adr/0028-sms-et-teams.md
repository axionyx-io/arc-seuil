# ADR-0028 — Notifications sortantes vers des tiers : passerelle SMS et Microsoft Teams

- Statut : proposed (13/11/2026, lot 4, vague 5)
- Exigences : INT-12 (passerelle SMS), NOT-07 (notification par SMS), URG-07 (SMS d'évacuation aux présents), INT-10 et
  NOT-06 (notification d'arrivée dans Teams), NOT-04 (contenu minimal des e-mails et des SMS)
- Revues : revue de sécurité (MEDIUM IRSF, MEDIUM RGPD-04), revue de code (MEDIUM réserve et verrou d'évacuation),
  revue finale du 13/11

## Contexte

Les notifications d'Arc Seuil partaient toutes par e-mail (`Notifier.email`, ADR-0011 pour les adaptateurs). Le cahier
des charges demande aussi le SMS (rappel, Wi-Fi, évacuation) et Teams (avis d'arrivée), sur des services tiers que ni
Axionyx ni le client n'a encore choisis (Q6 pour le SMS ; tenant Microsoft 365 de test pour Teams). Un SMS coûte et peut
être détourné (pompage vers des numéros surtaxés internationaux, IRSF) ; une alerte d'évacuation ne doit jamais être
bloquée par ces protections.

## Décision

1. **Mêmes règles que l'e-mail.** `Notifier.sms` et `Notifier.teams` sur le modèle de `Notifier.email` : liste blanche
   fermée de textes (`SmsText`, `TeamsText`), une ligne `notifications` par envoi (canal `sms` ou `teams`), remise en
   job sous verrou « queued → sending » (`SmsDeliveryJob`, `TeamsDeliveryJob`), texte rendu au moment de la remise et
   jamais stocké ni journalisé. Contenu minimal (NOT-04) contrôlé dans les trois langues par les specs.
2. **Adaptateurs sur contrat supposé.** `Sms::Gateway` (`config/sms_contract.yml`, API Messages de Twilio par défaut)
   et `Teams::Workflow` (`config/teams_contract.yml`, déclencheur « Workflows » de Teams ; les connecteurs Office 365
   sont retirés par Microsoft et Graph seul ne permet pas à une application sans bot d'écrire à un utilisateur).
   `verified: false` tant que `bin/contract-check sms` n'a pas été concordant (Teams : contrôle à faire sur le tenant
   de test). Mode affiché « unverified », jamais « real ». Réglables par entité (`tenants.settings`).
3. **Le visiteur choisit le SMS** (par participation, relayé par l'hôte à la pré-annonce, numéro du profil exigé).
   Rien ne part par SMS sans ce choix, sauf l'alerte d'évacuation réelle. L'hôte choisit Teams dans « Mes
   notifications » ; Teams n'est jamais proposé en production tant qu'il n'est que simulé.
4. **Anti-pompage.** Indicatifs permis (`SMS_ALLOWED_COUNTRY_CODES`, Suisse, Liechtenstein, France, Allemagne, Italie,
   Autriche par défaut ; réglables par entité) contrôlés avant toute file et dans l'adaptateur. Crédit RÉSERVÉ de façon
   atomique (`sms_credits`, UPDATE conditionnel) sur deux plafonds quotidiens : l'entité (300) et toute la plateforme
   (`SMS_PLATFORM_DAILY_MAX`) ; rendu si rien n'est parti.
5. **Évacuation à part.** L'alerte d'évacuation n'entre dans aucun plafond ordinaire : sa réserve est sa liste de
   destinataires, figée sous le verrou du site (`evacuation_sms`, au plus un SMS par passage présent, indicatifs
   contrôlés), envoyée en job HORS du verrou pour que l'appel nominal ne l'attende jamais ; elle n'est « partie » que
   si toute la liste l'est, et les non-envoyés se renvoient. Pendant un exercice : rien sans choix explicite, puis
   seulement aux visiteurs qui ont choisi le SMS.
6. **Effacement.** L'effacement d'une personne (RGPD-04) retire aussi ses SMS (destinataire E.164) des visites
   partagées.

## Conséquences

- Un fournisseur SMS se branche en réécrivant le contrat, sans code ; il reste à choisir (Q6) et à contrôler.
- Le jour des plafonds SMS est le jour UTC du serveur (documenté).
- Ce qui reste « ⚠️ réel » : INT-12, NOT-07, URG-07 jusqu'au contrôle du compte SMS choisi ; INT-10 et NOT-06 jusqu'au
  flux Teams contrôlé sur un tenant Microsoft 365 de test.

## Addendum du 27/11/2026 — instance de démonstration (proposé)

Ordre d'Axionyx du 27/11/2026 à 07h02 (transmis par écrit) : rendre exerçables
dans la démo les intégrations dont seul un simulateur existe (audit neutre du 26/11 : 11 ROUGE « aucune version simulée
dans la démo »). Sur l'instance de démonstration SEULEMENT (`SEUIL_DEMO_MODE=1`, `Seuil::Demo` : bandeau sur chaque
écran, entités fictives), le factice du SMS et de Teams est utilisable (`Seuil::Adapters.simulation_refused?`). Chaque
envoi simulé est marqué (`notifications.simulated`) et dit « simulé » à l'écran (« Envois », écran d'urgence, borne,
préférences) : jamais présenté comme un vrai message. Le texte des SMS reste jamais stocké (§1). Une production sans le
mode démonstration refuse toute simulation, comme avant (§3, `production_guard!`). À confirmer par Axionyx.

## Addendum du 27/11/2026 — Démonstration : SMS remplacé par un e-mail (proposé, soumis à l'accord écrit d'Axionyx, G5)

**Addendum soumis à l'accord écrit d'Axionyx (G5).** Les §1 à 6 ci-dessus ne changent pas.

Ordre d'Axionyx du 27/11/2026 à 21h07 (points 9 et 18), verbatim : « Alors tu remplaces le
SMS par un mail pour la démo. Merci. » ; précision du même moment, verbatim : « Tu changes pas le fait SMS, mais tu mets un
phrase démo avec mail seulement, un truc du genre ».

Sur l'instance de démonstration SEULEMENT (`SEUIL_DEMO_MODE=1` et `SEUIL_SMS_ADAPTER=demo_email`) :

1. **Adaptateur `Sms::DemoEmail`.** Branché par le registre comme les autres, mêmes contrôles qu'une passerelle (E.164,
   indicatifs permis, 320 caractères) ; simulé (mode « simulated ») : refusé au démarrage en production sans le mode
   démonstration, jamais livrable ni choisi par une entité hors démonstration (`production_guard!`,
   `simulation_refused?`, `SIMULATED_NAMES`) ; hors du mode démonstration, il refuse tout envoi. L'application reste en
   SMS partout (libellés, écrans, « Envois ») ; une phrase discrète dit « Démo : ce SMS est remis par e-mail. ».
2. **Remise par e-mail.** Le texte EXACT du SMS (liste blanche `SmsText`) part par un e-mail `DemoSmsMailer#sms` (objet
   « SMS (démonstration) — <début du texte> », numéro prévu masqué, heure dans le fuseau du site), toujours par
   `Notifier.email`, dans la boîte de démonstration (Mailpit interne : rien ne sort par SMTP), à l'adresse de la
   personne (participant de la visite dont le numéro d'accord SMS, sinon du profil, est le destinataire), sinon à la
   boîte réglée (`SEUIL_DEMO_SMS_MAILBOX`).
3. **Relais réel, liste blanche et plafond.** En plus, un vrai e-mail par l'API HTTP arc-notifications d'Axionyx
   (`DemoSmsRelayJob`, en job, délais 3 s / 5 s, jeton et URL dans `.env` seulement, aucun code d'Axionyx importé), si et
   seulement si l'adresse de la personne est dans `SEUIL_DEMO_SMS_EMAIL_ALLOWLIST` (revérifié au moment de l'appel) et
   sous le plafond `SEUIL_DEMO_SMS_EMAIL_DAILY_MAX` (défaut 30), réservé de façon atomique comme au §4 (`sms_credits`,
   portée `demo_relay`). Réussi seulement si HTTP 2xx, `status` « sent » ou « delivered » et `channel` « email » ; tout
   autre cas se replie : l'e-mail reste dans la boîte de démonstration, la ligne garde un code court
   (`notifications.demo_relay`, jamais le jeton), l'alerte d'évacuation n'est jamais retenue. Journalisé
   (`notification.demo_relayed`, code seulement).
4. **Exception au §1 (texte jamais stocké).** Pour l'aperçu de « Envois » (« Voir le SMS », façon écran de téléphone) et
   de l'écran d'urgence, le texte d'un SMS de DÉMONSTRATION est gardé chiffré (`notifications.demo_body`, `encrypts`),
   avec l'adresse de la personne chiffrée (`demo_email`) ; jamais pour un SMS hors démonstration, et « Envois » ne le
   montre qu'en mode démonstration. Supprimés avec la ligne : purge de conservation (avec la visite) et effacement
   RGPD-04 (§6).

Hors démonstration (production réelle, développement, test sans `SEUIL_DEMO_MODE`), rien ne change : passerelle réelle
et factice tels quels, aucun contenu stocké.
