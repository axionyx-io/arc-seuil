// Bandeau de démonstration (rendu par le serveur, shared/_demo_banner) dans la langue choisie sans recharger la page
// (borne, relecture du PDF du 28/11, lot C) : ses textes par langue sont dans data-texts ; langue absente = inchangé.
export function translateDemoBanner(locale: string, root: ParentNode = document): void {
  const banner = root.querySelector<HTMLElement>(".seuil-demo-banner[data-texts]");
  if (!banner) return;
  try {
    const texts = JSON.parse(banner.dataset.texts ?? "{}") as Record<string, string>;
    if (texts[locale]) banner.textContent = texts[locale];
  } catch {
    // Textes illisibles : le bandeau garde la langue du serveur.
  }
}
