// Thème choisi (ADR-0027) posé sur html[data-theme] AVANT l'affichage : chargé en <script src>
// bloquant dans le <head> des gabarits, avant la feuille de style (aucun éclair de thème) ; jamais en ligne (CSP sans
// script en ligne, spec/requests/no_inline_script_spec.rb). Sans choix retenu, la préférence du système s'applique.
try {
  var t = localStorage.getItem("seuil.theme");
  if (t === "light" || t === "dark") document.documentElement.dataset.theme = t;
} catch (e) {}
