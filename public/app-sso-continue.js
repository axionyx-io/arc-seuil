// Connexion unique (INT-09), sans script en ligne (CSP) :
// - départ : la page de l'application navigue vers le fournisseur (une redirection après le formulaire serait bloquée
//   par form-action 'self') ;
// - retour SAML : la réponse du fournisseur est relayée par le formulaire de la page, envoyé aussitôt.
// Les liens et boutons restent pour un navigateur sans script. Aucune donnée lue ni gardée par ce script.
const go = document.getElementById("sso-go");
if (go) window.location.assign(go.href);
document.getElementById("sso-continue")?.requestSubmit();
