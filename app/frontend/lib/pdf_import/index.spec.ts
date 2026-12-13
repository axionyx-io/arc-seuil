// Exigences couvertes : V2 point 16, revue pi-M1 (plafond de surface des images, même si pdf.js en livrait une).
import { describe, expect, it, vi } from "vitest";
import type { PDFDocumentProxy } from "pdfjs-dist";
import { imageBlob } from "./index";

describe("imageBlob : aucune allocation au-delà de 16 millions de pixels", () => {
  it("rend null (image « non reprise ») sans créer le tampon de 1,6 Go", async () => {
    const huge = { width: 20000, height: 20000, data: new Uint8Array(4) };
    const doc = {
      getPage: async () => ({ objs: { get: (_k: string, cb: (o: unknown) => void) => cb(huge) } }),
    } as unknown as PDFDocumentProxy;
    const create = vi.spyOn(document, "createElement");
    expect(await imageBlob(doc, { key: "img_p1_1", x: 0, y: 0, w: 10, h: 10 }, 1)).toBeNull();
    expect(create.mock.calls.map(([tag]) => tag)).not.toContain("canvas"); // refusé AVANT tout tampon
    create.mockRestore();
  });
});
