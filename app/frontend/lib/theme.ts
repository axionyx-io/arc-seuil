// Thème du back-office et du lien visiteur (ADR-0027) : préférence du système par défaut ; un choix explicite (bascule)
// est retenu dans le navigateur (réglage de présentation, aucune donnée personnelle) et posé sur html[data-theme]
// avant l'affichage par le gabarit (aucun flash). Le kiosque n'a pas de bascule : il suit le réglage de la tablette.
export type Theme = "light" | "dark";
const KEY = "seuil.theme";

export function storedTheme(): Theme | null {
  try {
    const value = localStorage.getItem(KEY);
    return value === "light" || value === "dark" ? value : null;
  } catch {
    return null;
  }
}

export function effectiveTheme(win: Window = window): Theme {
  return storedTheme() ?? (win.matchMedia?.("(prefers-color-scheme: dark)").matches ? "dark" : "light");
}

function systemTheme(win: Window): Theme {
  return win.matchMedia?.("(prefers-color-scheme: dark)").matches ? "dark" : "light";
}

// Thème réellement affiché, comme le calcule la feuille de style (backoffice.css) : html[data-theme] s'il est posé,
// sinon la préférence du système — jamais le choix retenu dans le navigateur, que la page n'applique pas forcément
// (choix « clair » retenu, gabarit sans script, système sombre → écran sombre et
// « Passer en mode sombre »).
export function currentTheme(doc: Document = document, win: Window = window): Theme {
  const shown = doc.documentElement.dataset.theme;
  return shown === "light" || shown === "dark" ? shown : systemTheme(win);
}

// Au démarrage de la page : le choix retenu est posé s'il ne l'est pas encore (gabarit sans script, script refusé).
export function ensureStoredTheme(doc: Document = document): void {
  const stored = storedTheme();
  if (stored && doc.documentElement.dataset.theme !== stored) doc.documentElement.dataset.theme = stored;
}

// Suit tout ce qui change le thème affiché pendant la session : préférence du système (sans effet si la page porte
// un choix), et choix fait dans un AUTRE onglet (événement « storage » : la page applique le même choix). Rappelle
// onChange avec le thème affiché ; rend la fonction qui arrête l'écoute.
export function watchSystemTheme(
  onChange: (theme: Theme) => void,
  win: Window = window,
  doc: Document = document,
): () => void {
  const query = win.matchMedia?.("(prefers-color-scheme: dark)");
  const onSystem = () => onChange(currentTheme(doc, win));
  const onStorage = (event: StorageEvent) => {
    if (event.key !== null && event.key !== KEY) return;
    const stored = storedTheme();
    if (stored) doc.documentElement.dataset.theme = stored;
    else delete doc.documentElement.dataset.theme;
    onChange(currentTheme(doc, win));
  };
  query?.addEventListener("change", onSystem);
  win.addEventListener?.("storage", onStorage);
  return () => {
    query?.removeEventListener("change", onSystem);
    win.removeEventListener?.("storage", onStorage);
  };
}

export function applyTheme(theme: Theme, doc: Document = document): void {
  doc.documentElement.dataset.theme = theme;
  try {
    localStorage.setItem(KEY, theme);
  } catch {
    // stockage indisponible (navigation privée) : le choix vaut pour la page seulement
  }
}
