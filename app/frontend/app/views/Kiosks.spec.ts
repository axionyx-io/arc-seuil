// Exigences couvertes : ADM-11, KIO-01 (recalage du jeu de démonstration gelé, décision du 28/11) : une borne
// révoquée ou jamais activée ne dit jamais « hors ligne depuis … », même avec une ancienne date de dernière activité ;
// seule une borne active hors ligne la donne.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Kiosks from "./Kiosks.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const old = "2026-11-12T14:00:00Z";
const row = (name: string, extra: Record<string, unknown>) => ({
  public_id: name,
  name,
  site: "Siège",
  site_id: "s1",
  time_zone: "Europe/Zurich",
  printer_name: null,
  active: false,
  online: false,
  last_seen_at: old,
  offline_since: null,
  revoked_at: null,
  ...extra,
});

describe("Bornes : dernière activité d'une borne révoquée ou jamais activée", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("dit « révoquée » ou « non activée », sans date ; « hors ligne depuis » seulement pour une borne active", async () => {
    setActivePinia(createPinia());
    vi.mocked(api).mockResolvedValue({
      kiosks: [
        row("Révoquée", { revoked_at: old }),
        row("Jamais activée", {}),
        row("Active", { active: true, offline_since: old }),
      ],
      sites: [{ public_id: "s1", name: "Siège" }],
    } as never);
    const wrapper = mount(Kiosks, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    const statuses = wrapper.findAll('[data-testid="kiosk-status"]').map((cell) => cell.text());
    expect(statuses[0]).toMatch(/^révoqué/);
    expect(statuses[0]).not.toMatch(/depuis|\d{2}:\d{2}/);
    expect(statuses[1]).not.toMatch(/depuis|\d{2}:\d{2}/);
    expect(statuses.slice(0, 2).join(" ")).not.toContain("12.11");
    expect(statuses[2]).toMatch(/^Hors ligne depuis /);
    wrapper.unmount();
  });
});

// Instabilité de la CI (02/12, kiosk_revoke_current_spec) et défaut réel : un clic sur « Révoquer » parti AVANT la réponse
// de /kiosk/state prenait la borne de cet appareil pour une autre (confirmation habituelle au lieu du panneau). Le clic
// attend désormais de savoir quelle borne est cet appareil.
describe("Bornes : révoquer avant de savoir quelle borne est cet appareil (ADM-11)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("ouvre le panneau de l'appareil courant même si /kiosk/state répond après le clic", async () => {
    setActivePinia(createPinia());
    useSessionStore().boot({
      user: { name: "Bea Keller" },
      tenant: { public_id: "t1", name: "Acme SA" },
      permissions: ["settings.manage"],
    } as never);
    vi.mocked(api).mockResolvedValue({
      kiosks: [row("Ma tablette", { active: true, online: true })],
      sites: [{ public_id: "s1", name: "Siège" }],
    } as never);
    let answer: (value: Response) => void = () => {};
    vi.stubGlobal(
      "fetch",
      vi.fn(() => new Promise<Response>((resolve) => (answer = resolve))),
    );
    const confirm = vi.spyOn(window, "confirm").mockReturnValue(false);
    const wrapper = mount(Kiosks, { global: { plugins: [createAppI18n("fr")] }, attachTo: document.body });
    await flushPromises();
    const button = wrapper.findAll("button").find((b) => b.text() === "Révoquer");
    void button!.trigger("click"); // /kiosk/state n'a pas encore répondu
    await flushPromises();
    answer(new Response(JSON.stringify({ kiosk: { public_id: "Ma tablette" } }), { status: 200 }));
    await flushPromises();
    expect(confirm).not.toHaveBeenCalled();
    expect(document.querySelector('[data-testid="kiosk-revoke-current"]')).not.toBeNull();
    wrapper.unmount();
  });
});
