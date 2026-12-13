# ADR-0007 — Authentification : LDAP, compte de secours TOTP, annuaires de recette

Statut : proposed · Date : 2026-10-22 · Exigences : SECU-03, SECU-08, INT-01, ADM-09, CDC §11

## Contexte
Le back-office n'est accessible qu'après authentification AD/LDAP, avec un compte local de secours à deux
facteurs ; aucun AD d'entreprise n'est disponible pour la recette du lot 0.

## Décision
- Adaptateur `Directory` (ADR-0011) : `Ldap` (net-ldap ; recherche avec compte de service puis bind avec le DN
  de l'utilisateur ; saveurs `active_directory` et `openldap` ; LDAPS/StartTLS ≥ TLS 1.2) et `Fake` (YAML).
- `Authentication::Login` : compte local (`source = local`) → bcrypt puis **TOTP obligatoire** (RFC 6238,
  anti-rejeu, 10 codes de secours hachés à usage unique) ; sinon annuaire → profil mis à jour (`ad_guid`) et rôles
  déduits des groupes (`group_role_mappings` par entité), retraits journalisés, attributions manuelles conservées.
- Sessions : cookie signé HttpOnly/SameSite=Lax, jeton en empreinte (`sessions`), 12 h ; entité choisie en session.
- Rack::Attack : 5 essais / 15 min par compte, 30 / 15 min par IP (un site sort souvent derrière une adresse),
  verrou journalisé ; limites API, kiosque et liens.
- Compte de secours créé hors interface : `bin/rails seuil:rescue_account[login,nom]` (mot de passe, URI otpauth
  et codes montrés une seule fois).
- Recette : **Samba AD DC** (profil `recette`, `bin/recette-ad`) prouve la connexion AD réelle (objectGUID,
  memberOf, userAccountControl) ; **OpenLDAP** (profil `ldap`, image Debian maison) vérifie le même contrat en CI.

- Identité d'annuaire = `objectGUID`/`entryUUID` : un utilisateur `ldap` existant qui porte le même login mais un
  autre GUID (compte de démonstration seedé, compte recréé dans l'AD) est rattaché au GUID réel à la connexion,
  journalisé `user.relinked` ; un rôle déjà déduit d'un autre groupe suit le groupe courant (recette du 22/10).
- Le verrou par compte compte les échecs : une connexion réussie remet à zéro les compteurs du compte et de
  l'adresse (`Rack::Attack.reset_login_counters!`), sinon six connexions normales en 15 minutes verrouillaient.
- Compte désactivé : l'adaptateur lève `AccountDisabled` avant la vérification du mot de passe, comme Active
  Directory (erreur 533), et l'écran affiche « Ce compte est désactivé » ; l'existence du compte est donc révélée
  à qui connaît le login, ce qui est accepté pour un back-office interne limité par Rack::Attack.

## Conséquences
Aucun mot de passe d'annuaire n'est stocké ; les rôles suivent les groupes à chaque connexion (INT-01, la
synchronisation horaire arrive au lot 2). Le compte de secours exige une relecture humaine à sa création.

## Avenant INT-09 — connexion unique OIDC et SAML (proposé le 14/11/2026, **accord écrit d'Axionyx requis**, règle 5)
Tant que cet avenant n'est pas accepté par écrit, la fonction reste désactivée par défaut (aucun fournisseur réglé).
- **OIDC par entité**, à côté du LDAP et du compte de secours : un fournisseur par entité (`sso_providers`), flux du code
  d'autorisation + PKCE S256, `state` et `nonce` à usage unique gardés dans la session chiffrée du navigateur (10 min).
- **Jeton d'identité** vérifié par `Oidc::IdToken` (OpenSSL de la bibliothèque standard, sans dépendance) : RS256
  seulement, clé RSA ≥ 2048 bits du JWKS (jamais une clé portée par le jeton), `iss` exact, `aud`/`azp`, `exp`/`nbf`/`iat`
  (tolérance 60 s, émis il y a 10 min au plus), `nonce` à temps constant.
- **Identité** = (fournisseur, émetteur, `sub` ou NameID) en empreinte HMAC (`sso_identities`) ; jamais de rattachement par login à
  un compte d'annuaire ou de secours ; le login doit appartenir à un **domaine prouvé** du fournisseur (DNS TXT ou
  opérateur), unique sur l'installation : une entité ne peut pas préempter les logins d'une autre.
- **Rôles** déduits des groupes du jeton (`groups` ou `roles`) par les correspondances `oidc:<groupe>` de l'entité du
  fournisseur seulement (même anti-élévation que les groupes AD) ; aucun rôle → refus. Changer le fournisseur exige
  `roles.manage` et toutes les permissions attribuables.
- **Résilience** (R1, R2) : découverte et JWKS en base, dernière version valable gardée, relue toutes les 6 h ; appels
  bornés à 5 s derrière `Seuil::CircuitBreaker`, clé `directory:oidc:<entité>:<empreinte émetteur+client>` ; aucune
  redirection automatique, le formulaire du compte de secours reste sur la page ; une session ouverte n'est pas
  revérifiée chez le fournisseur (12 h au plus).
- **SAML 2.0** : `ruby-saml` 1.18.1 (failles de contournement de signature de 2025 corrigées ; bundler-audit propre).
  Demande en HTTP-Redirect, réponse en HTTP-POST ; **assertion signée exigée** par le certificat réglé (RSA ≥ 2048,
  valable ; RSA-SHA-256 et empreintes SHA-256 au moins, SHA-1 refusé), une seule assertion (pas d'emballage XSW), audience = identifiant SP propre au fournisseur (`…/app/sso/saml/<fournisseur>`),
  destination, conditions et confirmation dans leur délai (60 s), `InResponseTo` = demande gardée en session (usage
  unique ; réponse non sollicitée refusée). La réponse postée d'un autre site arrive sans cookie de session (SameSite
  Lax) : l'ACS ne vérifie rien et la relaie par un formulaire de la page à `saml_finish`, où elle est vérifiée. Rôles
  par `saml:<groupe>`. Source des attributions déduites : `sso_group` (OIDC et SAML), distincte de `ad_group`.
- Recette réelle contre un locataire Entra de test : **en attente du locataire** (plan du lot 4, pièces à fournir).

## Alternatives écartées
Devise (surcouche inutile face au générateur Rails 8) ; mot de passe seul en secours ; OmniAuth et `openid_connect`
(dépendances lourdes pour un flux unique, rattachement par e-mail trop souvent proposé par défaut) ; flux ROPC (mot de
passe Microsoft saisi dans Arc Seuil, contraire à la MFA du fournisseur).
