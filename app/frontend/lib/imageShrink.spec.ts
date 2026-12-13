import { afterEach, describe, expect, it, vi } from "vitest";
import { isShrinkable, shrinkImage, targetSize } from "@/lib/imageShrink";

// Exigences couvertes : VIS-13 (photo de document réduite avant l'envoi pour tenir sous 5 Mo).
describe("imageShrink", () => {
  it("réduit une photo de 24 Mpx à 2400 px de côté en gardant ses proportions", () => {
    expect(targetSize(5712, 4284)).toEqual({ width: 2400, height: 1800 });
    expect(targetSize(4284, 5712)).toEqual({ width: 1800, height: 2400 });
  });

  it("laisse une image qui tient déjà dans 2400 px", () => {
    expect(targetSize(2400, 1600)).toBeNull();
  });

  it("n'essaie de réduire que du JPEG ou du PNG, et rend un PDF tel quel", async () => {
    const pdf = new File(["%PDF-1.4"], "assurance.pdf", { type: "application/pdf" });
    expect(isShrinkable(pdf)).toBe(false);
    expect(isShrinkable(new File([""], "a.jpg", { type: "image/jpeg" }))).toBe(true);
    expect(await shrinkImage(pdf, 5 * 1024 * 1024)).toBe(pdf);
  });

  afterEach(() => vi.unstubAllGlobals());

  // Revue d0809a2 : le JPEG n'a pas de transparence ; un PNG transparent de plus de 2400 px est posé sur fond blanc.
  it("pose un PNG transparent sur un fond blanc avant de le dessiner en JPEG", async () => {
    const calls: string[] = [];
    const context = {
      fillStyle: "",
      fillRect: () => calls.push(`fillRect ${context.fillStyle}`),
      drawImage: () => calls.push("drawImage"),
    };
    vi.stubGlobal("createImageBitmap", async () => ({ width: 4800, height: 3200, close: () => undefined }));
    const realCreate = document.createElement.bind(document);
    vi.spyOn(document, "createElement").mockImplementation((tag: string) => {
      if (tag !== "canvas") return realCreate(tag);
      return {
        width: 0,
        height: 0,
        getContext: () => context,
        toBlob: (resolve: (blob: Blob) => void) => resolve(new Blob(["jpeg"], { type: "image/jpeg" })),
      } as unknown as HTMLCanvasElement;
    });
    const png = new File(["png"], "plan.png", { type: "image/png" });
    const result = await shrinkImage(png, 5 * 1024 * 1024);
    expect(calls).toEqual(["fillRect #ffffff", "drawImage"]);
    expect([result.name, result.type]).toEqual(["plan.jpg", "image/jpeg"]);
    vi.restoreAllMocks();
  });
});
