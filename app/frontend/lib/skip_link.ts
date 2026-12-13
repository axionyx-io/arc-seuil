// Liens d'évitement sous le routeur à ancre (#/…) : un « href="#id" » suivi par le navigateur devient une route
// (« Écran introuvable », regeste clavier G 07/12, M3). Le clic (ou Entrée) pose le focus sur la cible, sans toucher à
// l'adresse ; la cible porte tabindex="-1".
export function followSkipLink(event: MouseEvent): void {
  const link = event.currentTarget as HTMLAnchorElement | null;
  const id = link?.getAttribute("href")?.replace(/^#/, "");
  const target = id ? document.getElementById(id) : null;
  if (!target) return;
  event.preventDefault();
  if (!target.hasAttribute("tabindex")) target.setAttribute("tabindex", "-1");
  target.focus({ preventScroll: true });
  target.scrollIntoView({ block: "start" });
}
