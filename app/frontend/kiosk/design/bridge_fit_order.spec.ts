// Exigences couvertes : V2-17 P5 (garde-fous MESURÉS sur le rendu réel). Revue Axionyx kd-m1 de 25983ae5 (Axionyx
// 08/12 15h48) : la mesure de repli (cadre sans image, WebKit hors de la vue) n'a lieu qu'APRÈS le resserrement
// programmé par KioskFrame, même retardé artificiellement : l'ordre tient à une cause, jamais à une durée. Lot après
// livraison (09/12) : kd-m3 (resserrement qui lève), kd-m4 (tablette tournée), kd-m5 (police arrivée après coup),
// kn-m3 (remesure sans brouillon pendant un déplacement : jamais prise pour son jugement).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createPinia, setActivePinia } from "pinia";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { GUARDS_FALLBACK_MS, startDesignBridge } from "@/kiosk/design/bridge";
import { fitScheduled, fitSettled } from "@/kiosk/layout/fit_gate";
import type { KioskContext } from "@/kiosk/types";
import { judge } from "@/app/studio/appearance/guard_undo";

const order = vi.hoisted(() => [] as string[]);
vi.mock("@/kiosk/design/guards", async (original) => ({
  ...(await original<typeof import("@/kiosk/design/guards")>()),
  measure: () => {
    order.push("mesure");
    return { screen: { left: 0, top: 0, width: 1024, height: 768 }, blocks: [], zones: [] };
  },
}));
vi.mock("@/kiosk/design/arrange", async (original) => ({
  ...(await original<typeof import("@/kiosk/design/arrange")>()),
  arrangedZones: () => ({}),
}));

const context = {
  kiosk: null,
  site: { public_id: "s1", name: "Siège", time_zone: "Europe/Zurich" },
  tenants: [
    {
      public_id: "acme",
      name: "Acme SA",
      colors: {},
      locales: ["fr"],
      default_locale: "fr",
      visitor_types: [],
    },
  ],
  locale: "fr",
  preview: { visitor_type: null, expires_at: "2026-12-02T20:00:00Z", design: true },
} as unknown as KioskContext;

// Cadre hors de la vue en WebKit : requestAnimationFrame accepté mais jamais rappelé ; minuteurs simulés.
function offscreenFrame() {
  const sent: { type: string }[] = [];
  const parent = { postMessage: (data: { type: string }) => sent.push(data) } as unknown as Window;
  const win = new EventTarget() as unknown as Window;
  Object.assign(win, {
    parent,
    location: { origin: "https://seuil.example" },
    document: Object.assign(new EventTarget(), {
      hasFocus: () => false,
      querySelector: () => null,
      body: null,
      fonts: new EventTarget(),
    }),
    requestAnimationFrame: () => 1,
    cancelAnimationFrame: () => undefined,
    setTimeout: (fn: () => void, ms: number) => setTimeout(fn, ms),
    clearTimeout: (id: number) => clearTimeout(id),
  });
  const deliver = (data: unknown) =>
    win.dispatchEvent(new MessageEvent("message", { data, origin: "https://seuil.example", source: parent }));
  return { win, sent, deliver };
}

describe("mesure des garde-fous après le resserrement (kd-m1)", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    order.length = 0;
    setActivePinia(createPinia());
    const store = useKioskStore();
    store.registerScreens(["welcome"]);
    store.boot(structuredClone(context));
  });
  afterEach(() => vi.useRealTimers());

  it("un resserrement retardé bien au-delà du repli est appliqué AVANT la mesure, une seule fois", () => {
    const { win, sent, deliver } = offscreenFrame();
    const stop = startDesignBridge(useKioskStore(), win);
    // Resserrement programmé, mais retardé (rendu lent) : sa propre voie ne passerait qu'à 1 s.
    const fit = () => {
      fitSettled(fit);
      order.push("resserrement");
    };
    fitScheduled(fit);
    const late = setTimeout(fit, 1000);
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts: {} });
    vi.advanceTimersByTime(GUARDS_FALLBACK_MS);
    expect(order).toEqual(["resserrement", "mesure"]);
    expect(sent.filter((m) => m.type === "guards")).toHaveLength(1);
    clearTimeout(late);
    vi.advanceTimersByTime(1000);
    expect(order).toEqual(["resserrement", "mesure"]); // rien d'autre : le resserrement appliqué s'est retiré
    stop();
  });

  it("sans resserrement en attente, la mesure de repli part seule au bout du délai", () => {
    const { win, sent, deliver } = offscreenFrame();
    const stop = startDesignBridge(useKioskStore(), win);
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts: {} });
    vi.advanceTimersByTime(GUARDS_FALLBACK_MS - 1);
    expect(order).toEqual([]);
    vi.advanceTimersByTime(1);
    expect(order).toEqual(["mesure"]);
    expect(sent.filter((m) => m.type === "guards")).toHaveLength(1);
    stop();
  });

  // kd-m3 : un resserrement qui lève ne prive pas le Studio de sa mesure ; l'erreur est signalée, jamais avalée.
  it("un resserrement qui lève : erreur signalée, la mesure part quand même, une seule fois", () => {
    const reported: unknown[] = [];
    const original = globalThis.reportError;
    globalThis.reportError = (error: unknown) => void reported.push(error);
    try {
      const { win, sent, deliver } = offscreenFrame();
      const stop = startDesignBridge(useKioskStore(), win);
      const broken = () => {
        fitSettled(broken);
        throw new Error("fit cassé");
      };
      const other = () => {
        fitSettled(other);
        order.push("resserrement");
      };
      fitScheduled(broken);
      fitScheduled(other);
      deliver({ source: "seuil-twin", v: 1, type: "parts", parts: {} });
      vi.advanceTimersByTime(GUARDS_FALLBACK_MS);
      expect(order).toEqual(["resserrement", "mesure"]);
      expect(sent.filter((m) => m.type === "guards")).toHaveLength(1);
      expect(reported.map((e) => (e as Error).message)).toEqual(["fit cassé"]);
      stop();
    } finally {
      globalThis.reportError = original;
    }
  });

  // kd-m4, kd-m5 : tablette tournée (cadre redimensionné) ou police arrivée après coup : nouvelle mesure, sans brouillon.
  it.each([
    ["resize", (win: Window) => win.dispatchEvent(new Event("resize"))],
    [
      "loadingdone",
      (win: Window) => (win.document.fonts as unknown as EventTarget).dispatchEvent(new Event("loadingdone")),
    ],
  ])("« %s » : une mesure part sans nouveau brouillon, et plus après l'arrêt du pont", (_name, fire) => {
    const { win, sent } = offscreenFrame();
    const stop = startDesignBridge(useKioskStore(), win);
    fire(win);
    vi.advanceTimersByTime(GUARDS_FALLBACK_MS);
    expect(sent.filter((m) => m.type === "guards")).toHaveLength(1);
    stop();
    fire(win);
    vi.advanceTimersByTime(GUARDS_FALLBACK_MS);
    expect(sent.filter((m) => m.type === "guards")).toHaveLength(1);
  });

  // kn-m3 (revue de code de b409fb36, Axionyx 08:54Z) : une remesure sans nouveau brouillon (rotation, police) porte le
  // numéro du DERNIER rendu reçu par la tablette. Pendant un déplacement en cours (rendu suivant attendu), elle est
  // « wait » : ni jugée, ni prise pour base (AppearanceTab.onGuards sort avant de toucher la base) ; seul le rapport
  // du rendu qui montre le déplacement le juge.
  it("remesure pendant un déplacement : même numéro que le rendu d'avant, jamais jugée ; le rendu suivant l'est", () => {
    const { win, sent, deliver } = offscreenFrame();
    const stop = startDesignBridge(useKioskStore(), win);
    const guards = () =>
      sent.filter((m) => m.type === "guards") as unknown as {
        render: number;
        zones: Record<string, string[]>;
      }[];
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts: { appearance: { render: 3 } } });
    vi.advanceTimersByTime(GUARDS_FALLBACK_MS);
    const pending = { zones: {}, render: 4 }; // déplacement poussé, rendu n°4 attendu
    win.dispatchEvent(new Event("resize")); // la tablette tourne avant que le rendu n°4 n'arrive
    vi.advanceTimersByTime(GUARDS_FALLBACK_MS);
    const remeasure = guards()[1];
    expect(remeasure.render).toBe(3);
    const clipped = [{ code: "required_clipped", block: "actions" }];
    expect(judge(clipped, remeasure, pending, new Set()).verdict).toBe("wait");
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts: { appearance: { render: 4 } } });
    vi.advanceTimersByTime(GUARDS_FALLBACK_MS);
    const shown = guards()[2];
    expect(shown.render).toBe(4);
    expect(judge(clipped, shown, pending, new Set()).verdict).toBe("undo");
    expect(judge([], shown, pending, new Set()).verdict).toBe("keep");
    stop();
  });
});
