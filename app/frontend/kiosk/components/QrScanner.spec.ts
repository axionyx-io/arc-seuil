import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import QrScanner from "./QrScanner.vue";
import { createAppI18n } from "@/lib/i18n";

// Exigences couvertes : KIO-03 (arrivée par QR), SECU-02 (CSP). Revue du 12/11 (T17) : le cadre de visée de qr-scanner
// pose un attribut style, bloqué par la CSP de la borne ; il reste désactivé, le cadre vient de notre CSS.
const created: Record<string, unknown>[] = [];
vi.mock("qr-scanner", () => ({
  default: class {
    constructor(_video: HTMLVideoElement, _onDecode: unknown, options: Record<string, unknown>) {
      created.push(options);
    }
    start = () => Promise.resolve();
    stop = () => undefined;
    destroy = () => undefined;
  },
}));

describe("QrScanner", () => {
  afterEach(() => {
    created.length = 0;
    vi.unstubAllGlobals();
  });

  it("n'active aucun surlignage de la bibliothèque et dessine son cadre par une classe CSS", async () => {
    vi.stubGlobal("navigator", { ...navigator, mediaDevices: { getUserMedia: () => Promise.resolve({}) } });
    const wrapper = mount(QrScanner, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    expect(created).toHaveLength(1);
    expect(created[0]).toMatchObject({ highlightScanRegion: false, highlightCodeOutline: false });
    expect(wrapper.find(".qr-scanner__frame video.qr-scanner__video").exists()).toBe(true);
    expect(wrapper.html()).not.toContain("style=");
  });
});
