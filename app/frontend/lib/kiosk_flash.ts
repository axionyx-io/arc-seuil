// Message du serveur à la borne (« Tablette activée ») : DANS la page, au-dessus de l'en-tête ; le retirer fait remonter
// l'écran. Il disparaît après l'action du premier toucher (click), ou à `delay` ms hors appui ; jamais pendant un appui
// (le bouton touché quitterait le doigt). Un appui en cours au moment du délai : retiré à sa fin (relâché ou annulé).
// Sa hauteur est retirée de celle de l'écran (--kiosk-flash-h, ui.css) : sur une tablette où
// l'écran fait toute la hauteur visible, le message repoussait la page et coupait le pied (nom du site et entrée) ;
// remesurée quand la fenêtre change (rotation), remise à 0 au retrait.
export function dismissKioskFlashes(flashes: Element[], win: Window = window, delay = 8000): void {
  if (flashes.length === 0) return;
  let pressed = false;
  let due = false;
  let done = false;
  const root = flashes[0].ownerDocument?.documentElement;
  const measure = () => {
    const height = done ? 0 : flashes.reduce((sum, el) => sum + el.getBoundingClientRect().height, 0);
    root?.style.setProperty("--kiosk-flash-h", `${Math.ceil(height)}px`);
  };
  measure();
  win.addEventListener("resize", measure);
  const dismiss = () => {
    if (done) return;
    done = true;
    flashes.forEach((el) => el.remove());
    win.removeEventListener("resize", measure);
    measure();
  };
  const release = () => {
    pressed = false;
    if (due) win.setTimeout(dismiss, 0);
  };
  win.addEventListener("pointerdown", () => (pressed = true), { capture: true });
  win.addEventListener("pointerup", release, { capture: true });
  win.addEventListener("pointercancel", release, { capture: true }); // appui annulé (défilement) : plus de click à attendre
  win.addEventListener("click", () => win.setTimeout(dismiss, 0), { once: true });
  win.setTimeout(() => (pressed ? (due = true) : dismiss()), delay);
}
