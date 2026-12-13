// Ouverture de tout <dialog> modal du produit (décision Axionyx du 02/12 23h37, BLOQUANT WebKit/Firefox du contrôle au
// geste) : returnValue est CONSERVÉ d'une ouverture à l'autre hors Chromium ; un code qui le lirait à la fermeture
// validerait l'action sur Échap. Une seule aide : returnValue remis à "" avant CHAQUE showModal. Échap = « fermer sans
// effet » partout (les actions ne partent que du clic sur leur bouton, jamais de returnValue).
export function openDialog(dialog: HTMLDialogElement | null | undefined): void {
  if (!dialog) return;
  dialog.returnValue = "";
  if (!dialog.open) dialog.showModal();
}
