// Couleur de l'entité sur l'en-tête de l'aperçu du pass (OPT-03) : posée par le CSSOM depuis les attributs data-
// (la CSP refuse tout style et tout script en ligne), encre choisie côté serveur (ColorContrast.ink, AA).
document.addEventListener("DOMContentLoaded", function () {
  var pass = document.querySelector(".wallet-pass[data-color]");
  if (pass) {
    pass.style.setProperty("--pass-color", pass.dataset.color);
    pass.style.setProperty("--pass-ink", pass.dataset.ink);
  }
});
