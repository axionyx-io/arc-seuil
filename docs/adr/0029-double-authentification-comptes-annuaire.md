# ADR-0029 — Double authentification des comptes de l'annuaire : suspension temporaire, jamais de verrou durable

- Statut : accepted (27/11/2026 15h0x, accord écrit d'Axionyx ; Axionyx peut
  la renverser)
- Exigences : SECU-03 (authentification du back-office), SECU-08 (verrouillage après échecs), URG-02 à URG-07
  (accès de la sécurité pendant une évacuation)
- Origine : demande d'Axionyx du 27/11 13h15, « il me faut une authentification 2FA aussi à l'arrivée d'Arc Seuil »

## Contexte

Jusqu'au 27/11, seul le compte local de secours avait un second facteur (TOTP) et un verrou durable après 10 échecs
(SECU-08, décision d'Axionyx du 16/11). Les comptes de l'annuaire n'étaient jamais verrouillés par Seuil : leur politique
appartient à l'annuaire, et un verrou côté Seuil permettrait d'empêcher un hôte ou la sécurité de se connecter, même
pendant une évacuation. La double authentification de tous les comptes (réglage d'entité `two_factor_required`) a
d'abord repris le verrou durable du compte de secours pour les comptes de l'annuaire : un attaquant qui connaît un mot
de passe pouvait alors bloquer durablement la sécurité en tapant 10 codes faux.

## Décision

1. **Un compte de l'annuaire n'est jamais verrouillé durablement par Seuil.** 10 codes faux du second facteur
   (`User::LOCK_AFTER`) donnent une **suspension temporaire** de `login.lock_period_minutes` (15 minutes), la même durée
   que la limite des mots de passe (Rack::Attack, `app/login/login`). Elle se lève seule ; un administrateur de l'entité
   peut la lever plus tôt depuis « Rôles » (journal `two_factor.unlocked`). Après expiration, nouveau décompte.
2. **Alerte à chaque suspension** : e-mail aux autres administrateurs actifs de chaque entité du compte
   (`TwoFactorSuspensionAlert`, gabarit `AdminMailer#two_factor_suspended` par `Notifier.email`, contenu minimal :
   identifiant, heure, durée ; ni adresse IP, ni code essayé) et journal global `two_factor.suspended`.
3. **Le verrou durable reste réservé au compte local de secours** (SECU-08 inchangé).
4. Les échecs du mot de passe d'un compte de l'annuaire restent à la politique de l'annuaire ; la connexion unique
   n'est pas concernée (second facteur du fournisseur d'identité).

## Conséquences

- Pire cas pour un attaquant qui connaît le mot de passe : la cible est empêchée 15 minutes à la fois, et les
  administrateurs sont prévenus à chaque fois (et peuvent lever la suspension, puis faire changer le mot de passe).
- Pas de verrou qui exigerait une intervention pendant une évacuation.
- Specs : `spec/requests/app/two_factor_spec.rb` (suspension de 15 minutes levée seule, alerte, compte de secours
  toujours durable), `spec/mailers/all_templates_minimal_content_spec.rb` (contenu minimal du nouveau gabarit).
