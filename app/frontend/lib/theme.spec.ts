import { afterEach, describe, expect, it, vi } from "vitest";
import { currentTheme, ensureStoredTheme, watchSystemTheme } from "@/lib/theme";

// Audit neutre du 26/11 : « Passer en mode sombre » proposé sur un écran déjà sombre. Le libellé suit le thème affiché.
function fakeWindow(dark: boolean) {
  const listeners: (() => void)[] = [];
  const query = {
    matches: dark,
    addEventListener: (_: string, l: () => void) => listeners.push(l),
    removeEventListener: vi.fn(),
  };
  return { win: { matchMedia: () => query } as unknown as Window, query, listeners };
}

describe("thème affiché (ADR-0027)", () => {
  afterEach(() => {
    delete document.documentElement.dataset.theme;
    localStorage.clear();
  });

  it("lit le thème posé sur la page avant la préférence du système", () => {
    document.documentElement.dataset.theme = "dark";
    expect(currentTheme(document, fakeWindow(false).win)).toBe("dark");
    delete document.documentElement.dataset.theme;
    expect(currentTheme(document, fakeWindow(true).win)).toBe("dark");
  });

  it("suit le système qui passe au sombre tant qu'aucun choix n'est retenu", () => {
    const { win, query, listeners } = fakeWindow(false);
    const seen: string[] = [];
    watchSystemTheme((t) => seen.push(t), win);
    query.matches = true;
    listeners.forEach((l) => l());
    expect(seen).toEqual(["dark"]);
    // Choix posé sur la page : le système qui bascule ne change plus le thème affiché.
    document.documentElement.dataset.theme = "light";
    listeners.forEach((l) => l());
    expect(seen).toEqual(["dark", "light"]);
  });
});

// (ordre d'Axionyx du 28/11, lot C) : cause du « Passer en mode sombre » sur un écran sombre. Le
// gabarit de /app ne posait pas le choix retenu, et currentTheme() se rabattait sur ce choix au lieu du système :
// choix « clair » retenu + système sombre = écran sombre, libellé « mode sombre ».
describe("thème affiché quand le choix retenu n'est pas posé sur la page", () => {
  afterEach(() => {
    delete document.documentElement.dataset.theme;
    localStorage.clear();
  });

  it("currentTheme suit ce que la feuille de style affiche (système), pas le choix retenu", () => {
    localStorage.setItem("seuil.theme", "light");
    expect(currentTheme(document, fakeWindow(true).win)).toBe("dark");
  });

  it("ensureStoredTheme pose le choix retenu sur la page", () => {
    localStorage.setItem("seuil.theme", "light");
    ensureStoredTheme();
    expect(document.documentElement.dataset.theme).toBe("light");
    expect(currentTheme(document, fakeWindow(true).win)).toBe("light");
  });

  it("un choix fait dans un autre onglet (storage) est appliqué et rapporté", () => {
    const { win } = fakeWindow(false);
    const events: Record<string, (e: StorageEvent) => void> = {};
    Object.assign(win, { addEventListener: (n: string, l: (e: StorageEvent) => void) => (events[n] = l) });
    const seen: string[] = [];
    watchSystemTheme((t) => seen.push(t), win);
    localStorage.setItem("seuil.theme", "dark");
    events.storage(new StorageEvent("storage", { key: "seuil.theme" }));
    expect(document.documentElement.dataset.theme).toBe("dark");
    expect(seen).toEqual(["dark"]);
  });
});
