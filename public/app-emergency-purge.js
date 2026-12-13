// Page de connexion du back-office (G5 PC3) : aucune session ici, donc aucune copie hors ligne de la liste d'urgence
// ne doit rester sur le poste (session expirée, refusée ou fermée ailleurs). Effacement local et message « clear » ;
// la clé non extractible de la copie (IndexedDB « seuil-offline ») est effacée aussi.
(async () => {
  try { if ("indexedDB" in window) indexedDB.deleteDatabase("seuil-offline"); } catch { /* stockage refusé : rien à effacer */ }
  if (!("caches" in window)) return;
  navigator.serviceWorker?.controller?.postMessage({ type: "clear" });
  for (const name of await caches.keys()) if (name.startsWith("seuil-emergency")) await caches.delete(name);
})();
