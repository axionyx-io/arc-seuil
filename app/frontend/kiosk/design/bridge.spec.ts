// Exigences couvertes : V2-17 E2 (le brouillon change la tablette simulée sans aller-retour serveur), contrat
// contrat du jumeau et de la publication §5 (messages seuil-twin v1, origine vérifiée, parts appliquées par leur lot).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createPinia, setActivePinia } from "pinia";
import { nextTick } from "vue";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { startDesignBridge } from "@/kiosk/design/bridge";
import { registerDesignPart } from "@/kiosk/design/parts";
import type { KioskContext, KioskTenant } from "@/kiosk/types";

const tenant: KioskTenant = {
  public_id: "acme",
  name: "Acme SA",
  colors: { primary: "#1f4e79" },
  locales: ["fr", "de", "en"],
  default_locale: "fr",
  visitor_types: [],
};
const context: KioskContext = {
  kiosk: null,
  site: { public_id: "s1", name: "Siège", time_zone: "Europe/Zurich" },
  tenants: [tenant],
  locale: "fr",
  preview: { visitor_type: null, expires_at: "2026-12-02T20:00:00Z", design: true },
} as KioskContext;

// Fenêtre de l'iframe simulée : parent distinct, même origine ; les messages du parent sont capturés.
function frameWindow() {
  const sent: unknown[] = [];
  const parent = { postMessage: (data: unknown) => sent.push(data) } as unknown as Window;
  const target = new EventTarget() as unknown as Window;
  Object.assign(target, { parent, location: { origin: "https://seuil.example" } });
  const deliver = (data: unknown, origin = "https://seuil.example", source: unknown = parent) =>
    target.dispatchEvent(new MessageEvent("message", { data, origin, source: source as Window }));
  return { win: target, sent, deliver, parent };
}

describe("pont du jumeau de tablette (V2-17/18)", () => {
  let store: ReturnType<typeof useKioskStore>;
  beforeEach(() => {
    setActivePinia(createPinia());
    store = useKioskStore();
    store.registerScreens(["welcome", "identity", "summary"]);
    store.boot(structuredClone(context));
    registerDesignPart("demo", (t, part) => ({ ...t, name: String((part as { name: string }).name) }));
  });
  afterEach(() => vi.restoreAllMocks());

  it("annonce « ready » au parent, applique la part brouillon et repart toujours de l'entité servie", () => {
    const { win, sent, deliver } = frameWindow();
    startDesignBridge(store, win);
    expect(sent[0]).toMatchObject({ source: "seuil-twin", v: 1, type: "ready", screen: "welcome" });
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts: { demo: { name: "Acme brouillon" } } });
    expect(store.tenants[0].name).toBe("Acme brouillon");
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts: {} });
    expect(store.tenants[0].name).toBe("Acme SA");
  });

  // DECISIONS Axionyx 05h34 : anneau sur le cadre et Échap qui ressort ; focus reçu pendant le chargement compris.
  it("signale focus, blur et Échap au parent, et le focus déjà là au démarrage", () => {
    const { win, sent } = frameWindow();
    Object.assign(win, { document: Object.assign(new EventTarget(), { hasFocus: () => true }) });
    startDesignBridge(store, win);
    expect(sent.map((m) => (m as { type: string }).type)).toEqual(["ready", "focus"]);
    win.dispatchEvent(new Event("blur"));
    win.dispatchEvent(new Event("focus"));
    win.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    expect(sent.slice(2).map((m) => (m as { type: string }).type)).toEqual(["blur", "focus", "escape"]);
  });

  // Regeste clavier G 07/12, M2 (Firefox) : sans évènement « focus » de la fenêtre, un élément de la tablette qui prend
  // le focus (focusin) ou un Tab relâché dans la tablette signale le focus au parent.
  it("signale le focus sur focusin et sur Tab relâché dans la tablette, sans évènement de fenêtre", () => {
    const { win, sent } = frameWindow();
    const doc = Object.assign(new EventTarget(), { hasFocus: (): boolean => false });
    Object.assign(win, { document: doc });
    const stop = startDesignBridge(store, win);
    expect(sent.map((m) => (m as { type: string }).type)).toEqual(["ready"]);
    doc.dispatchEvent(new Event("focusin"));
    doc.hasFocus = () => true;
    doc.dispatchEvent(new KeyboardEvent("keyup", { key: "Tab" }));
    doc.dispatchEvent(new KeyboardEvent("keyup", { key: "a" }));
    expect(sent.slice(1).map((m) => (m as { type: string }).type)).toEqual(["focus", "focus"]);
    stop();
    doc.dispatchEvent(new Event("focusin"));
    expect(sent).toHaveLength(3);
  });

  it("ignore un message d'une autre origine, d'une autre fenêtre ou d'un autre format", () => {
    const { win, deliver } = frameWindow();
    startDesignBridge(store, win);
    const parts = { demo: { name: "Pirate" } };
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts }, "https://evil.example");
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts }, "https://seuil.example", {});
    deliver({ source: "autre", v: 1, type: "parts", parts });
    deliver({ source: "seuil-twin", v: 2, type: "parts", parts });
    expect(store.tenants[0].name).toBe("Acme SA");
  });

  it("change d'écran seulement vers un écran connu et le signale au parent ; part inconnue signalée", async () => {
    const { win, sent, deliver } = frameWindow();
    startDesignBridge(store, win);
    deliver({ source: "seuil-twin", v: 1, type: "screen", screen: "inexistant" });
    expect(store.screen).toBe("welcome");
    deliver({ source: "seuil-twin", v: 1, type: "screen", screen: "summary" });
    await nextTick();
    expect(store.screen).toBe("summary");
    expect(sent).toContainEqual(expect.objectContaining({ type: "screen", screen: "summary" }));
    // « journeys » est branchée par le point 14 (journeys_part.ts) : une part encore inconnue sert d'exemple.
    deliver({ source: "seuil-twin", v: 1, type: "parts", parts: { pas_encore_branchee: {} } });
    expect(sent).toContainEqual(
      expect.objectContaining({ type: "error", reason: "unknown_parts", parts: ["pas_encore_branchee"] }),
    );
  });
});
