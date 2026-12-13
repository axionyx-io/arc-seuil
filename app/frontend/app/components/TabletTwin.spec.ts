// Exigences couvertes : V2-17/18 (jumeau de tablette du Studio), WCAG 2.4.7. Regeste clavier G du 07/12, M2 : sous
// Firefox, la page de la tablette ne reçoit pas d'évènement « focus » quand Tab y entre ; l'anneau ne doit pas dépendre
// du pont. Le Studio lit lui-même où est le focus (document.activeElement === le cadre).
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import TabletTwin from "./TabletTwin.vue";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));
// jsdom n'a pas ResizeObserver (mise à l'échelle sans objet ici).
vi.stubGlobal(
  "ResizeObserver",
  class {
    observe() {}
    disconnect() {}
  },
);

const settle = async () => {
  await flushPromises();
  await new Promise((resolve) => setTimeout(resolve, 0));
};

describe("TabletTwin : anneau de focus sans message du pont", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("pose l'anneau sur la coque quand le focus entre dans le cadre, l'ôte quand il en sort", async () => {
    vi.mocked(api).mockResolvedValue({
      url: "about:blank",
      expires_at: new Date(Date.now() + 600_000).toISOString(),
    } as never);
    const wrapper = mount(TabletTwin, {
      props: { site: "s1", label: "Tablette", interactive: true },
      attachTo: document.body,
    });
    await settle();
    const frame = wrapper.get("iframe").element as HTMLIFrameElement;
    const device = wrapper.get(".tablet-twin__device");
    expect(device.classes()).not.toContain("tablet-twin__device--focused");

    frame.focus();
    expect(document.activeElement).toBe(frame);
    window.dispatchEvent(new Event("blur")); // la page parente perd le focus au profit du cadre ; aucun message du pont
    await settle();
    expect(device.classes()).toContain("tablet-twin__device--focused");

    frame.blur();
    window.dispatchEvent(new Event("focus"));
    await settle();
    expect(device.classes()).not.toContain("tablet-twin__device--focused");
    wrapper.unmount();
  });

  // Firefox (regeste 07/12 07:45, M2) : au Tab qui entre dans la tablette, la page ne reçoit que la touche.
  it("relit l'élément actif à la touche Tab, sans autre évènement", async () => {
    vi.mocked(api).mockResolvedValue({
      url: "about:blank",
      expires_at: new Date(Date.now() + 600_000).toISOString(),
    } as never);
    const wrapper = mount(TabletTwin, {
      props: { site: "s1", label: "Tablette", interactive: true },
      attachTo: document.body,
    });
    await settle();
    const frame = wrapper.get("iframe").element as HTMLIFrameElement;
    const device = wrapper.get(".tablet-twin__device");
    const quiet = (event: Event) => event.stopImmediatePropagation();
    document.addEventListener("focusin", quiet, true); // aucun évènement de focus ne parvient au Studio
    frame.focus();
    document.removeEventListener("focusin", quiet, true);
    await settle();
    expect(device.classes()).not.toContain("tablet-twin__device--focused");
    document.dispatchEvent(new KeyboardEvent("keydown", { key: "Tab" }));
    await new Promise((resolve) => setTimeout(resolve, 100));
    expect(device.classes()).toContain("tablet-twin__device--focused");
    wrapper.unmount();
  });
});

// Base+1 m1 (regeste G du 07/12 07:45) : pendant le chargement de la tablette, le pont n'est pas encore là ; si le focus
// entrait dans le cadre, Échap n'y serait relayé par personne et ne ferait rien. Tant que le pont n'a pas dit « ready »,
// le cadre est INERTE et hors tabulation : Tab et Échap restent au Studio. Dès « ready », il redevient focalisable.
describe("TabletTwin : cadre inerte tant que le pont n'est pas prêt (m1)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  const ready = (frame: HTMLIFrameElement) =>
    window.dispatchEvent(
      new MessageEvent("message", {
        data: { source: "seuil-twin", v: 1, type: "ready" },
        origin: window.location.origin,
        source: frame.contentWindow,
      }),
    );

  it("plein écran : inerte et hors tabulation pendant le chargement, focalisable après « ready »", async () => {
    vi.mocked(api).mockResolvedValue({
      url: "about:blank",
      expires_at: new Date(Date.now() + 600_000).toISOString(),
    } as never);
    const wrapper = mount(TabletTwin, {
      props: { site: "s1", label: "Tablette", interactive: true },
      attachTo: document.body,
    });
    await settle();
    const frame = wrapper.get("iframe").element as HTMLIFrameElement;
    expect(frame.hasAttribute("inert")).toBe(true);
    expect(frame.getAttribute("tabindex")).toBe("-1");

    ready(frame);
    await settle();
    expect(frame.hasAttribute("inert")).toBe(false);
    expect(frame.getAttribute("tabindex")).toBe("0");
    wrapper.unmount();
  });

  it("aperçu intégré (non interactif) : jamais dans la tabulation, même prêt", async () => {
    vi.mocked(api).mockResolvedValue({
      url: "about:blank",
      expires_at: new Date(Date.now() + 600_000).toISOString(),
    } as never);
    const wrapper = mount(TabletTwin, { props: { site: "s1", label: "Tablette" }, attachTo: document.body });
    await settle();
    const frame = wrapper.get("iframe").element as HTMLIFrameElement;
    ready(frame);
    await settle();
    expect(frame.getAttribute("tabindex")).toBe("-1");
    wrapper.unmount();
  });
});
