// Exigences couvertes : V2-17 F, DECISIONS Axionyx 03/12 04h17 (contraste du logo : jamais de refus, second logo pris
// automatiquement là où il contraste mieux, avertissement sous 3:1).
import { describe, expect, it } from "vitest";
import { cssLuminance, pickLogo, pixelsLuminance, ratio, rgbLuminance } from "@/kiosk/layout/logo_contrast";

const white = rgbLuminance(255, 255, 255);
const black = rgbLuminance(0, 0, 0);
const teal = rgbLuminance(0x1f, 0x6f, 0x78);
const light = rgbLuminance(0xf3, 0xf4, 0xf6);

describe("contraste du logo", () => {
  it("calcule le rapport WCAG (blanc / noir = 21:1)", () => {
    expect(ratio(white, black)).toBeCloseTo(21, 1);
    expect(ratio(black, white)).toBeCloseTo(21, 1);
  });

  it("lit le fond calculé, ignore un fond transparent", () => {
    expect(cssLuminance("rgb(255, 255, 255)")).toBeCloseTo(1, 3);
    expect(cssLuminance("rgba(0, 0, 0, 0)")).toBeNull();
    expect(cssLuminance("transparent")).toBeNull();
  });

  it("moyenne des seuls pixels opaques (un logo sur fond transparent)", () => {
    const pixels = [255, 255, 255, 255, 0, 0, 0, 0, 255, 255, 255, 255];
    expect(pixelsLuminance(pixels)).toBeCloseTo(1, 3);
    expect(pixelsLuminance([0, 0, 0, 0])).toBeNull();
  });

  it("prend le logo qui se voit le mieux sur le fond de sa zone", () => {
    const candidates = [
      { src: "logo-blanc", luminance: white },
      { src: "logo-fonce", luminance: black },
    ];
    expect(pickLogo(candidates, light)?.src).toBe("logo-fonce"); // fond clair : le foncé
    expect(pickLogo(candidates, teal)?.src).toBe("logo-blanc"); // colonne de marque : le blanc
  });

  it("sans second logo ou sans mesure : le logo principal, rapport connu ou non", () => {
    expect(pickLogo([{ src: "logo", luminance: white }], light)).toEqual({
      src: "logo",
      ratio: expect.any(Number),
    });
    expect(pickLogo([{ src: "logo", luminance: white }], light)!.ratio!).toBeLessThan(3);
    expect(
      pickLogo(
        [
          { src: "logo", luminance: null },
          { src: "alt", luminance: null },
        ],
        light,
      ),
    ).toEqual({
      src: "logo",
      ratio: null,
    });
  });
});
