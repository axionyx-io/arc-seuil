// V2 point 15, geste tôt de relecture2 du 08/12 (M2), décision d'Axionyx du 08/12 04h56 : contraste de chaque texte
// coloré contre le fond RÉEL de sa zone, avertissement sous 4,5:1.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { backgroundOf, measureTextContrast, parseColor } from "@/kiosk/design/text_contrast";

describe("contraste des textes riches dans la tablette simulée", () => {
  beforeEach(() => {
    // jsdom ne met rien en page : toute zone compte comme affichée.
    vi.spyOn(Element.prototype, "getClientRects").mockReturnValue([{}] as unknown as DOMRectList);
  });
  afterEach(() => {
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  it("lit rgb(), rgba() et la notation à barre oblique", () => {
    expect(parseColor("rgb(31, 78, 121)")).toEqual([31, 78, 121, 1]);
    expect(parseColor("rgba(0, 0, 0, 0)")).toEqual([0, 0, 0, 0]);
    expect(parseColor("rgb(0 0 0 / 45%)")).toEqual([0, 0, 0, 0.45]);
    expect(parseColor("transparent")).toBeNull();
  });

  it("mot ROUGE sur le panneau BLEU de l'accueil : signalé, avec le mot et le rapport", () => {
    document.body.innerHTML = `<div style="background-color: rgb(31, 78, 121)"><h1 data-testid="welcome">
      <span class="rt rt-inline">Bienvenue <span class="rt-c-red-700" style="color: rgb(185, 28, 28)">AUJOURD'HUI</span></span></h1></div>`;
    const result = measureTextContrast();
    expect(result.present).toEqual(["welcome"]);
    expect(result.low).toHaveLength(1);
    expect(result.low[0]).toMatchObject({ key: "welcome", sample: "AUJOURD'HUI" });
    expect(result.low[0].ratio).toBeLessThan(1.5);
  });

  it("bloc « Texte » de l'accueil : mesuré sous la clé block:<id>, avec le fond réel de sa zone", () => {
    document.body.innerHTML = `<div class="kiosk-zone" style="background-color: rgb(31, 78, 121)"><div data-block="text" data-block-id="text">
      <div class="kiosk-rich"><p><span class="rt-c-red-900" style="color: rgb(127, 29, 29)">Accueil</span></p></div></div></div>`;
    const result = measureTextContrast();
    expect(result.present).toEqual(["block:text"]);
    expect(result.grounds).toEqual({ "block:text": "#1f4e79" });
    expect(result.low[0]).toMatchObject({ key: "block:text", sample: "Accueil" });
    expect(result.low[0].ratio).toBeLessThan(1.5);
  });

  it("couleur lisible sur fond blanc : rien ; surlignage clair sous un texte clair : signalé", () => {
    document.body.innerHTML = `<div style="background-color: rgb(255, 255, 255)"><p data-testid="farewell">
      <span class="rt-c-blue-900" style="color: rgb(30, 58, 138)">Merci</span></p>
      <p data-testid="instructions"><mark class="rt-hl-yellow" style="background-color: rgb(254, 240, 138); color: rgb(255, 255, 255)">Badge</mark></p></div>`;
    const result = measureTextContrast();
    expect(result.present).toEqual(["farewell", "instructions"]);
    expect(result.low.map((item) => item.key)).toEqual(["instructions"]);
  });

  it("fond translucide composé sur le fond du dessous ; fond en image : inconnu, rien affirmé", () => {
    document.body.innerHTML = `<div id="under" style="background-color: rgb(0, 0, 0)"><div id="veil" style="background-color: rgba(255, 255, 255, 0.5)">
      <span id="t">x</span></div></div><div style="background-image: url(x.png)"><span id="img">y</span></div>`;
    expect(backgroundOf(document.getElementById("t"))).toEqual([127.5, 127.5, 127.5, 1]);
    expect(backgroundOf(document.getElementById("img"))).toBeNull();
  });
});
