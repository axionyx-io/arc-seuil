import { describe, expect, it, vi } from "vitest";
import { footOf, revealDelta, revealFieldBlock } from "@/kiosk/lib/reveal_field";

// Exigences couvertes : KIO-04, V2-2 (point 2, réel de la revue de code du 12/12 : bloc du champ entier entre carte et pied).
describe("bloc du champ ramené entre le haut de la carte et le pied", () => {
  it("ne bouge pas un bloc déjà visible avec sa marge", () => {
    expect(revealDelta(100, 200, 16, 563)).toBe(0);
  });
  it("descend d'autant que l'aide passe sous le pied, plus la marge", () => {
    // WebKit 1024 × 768 : aide d'E-mail 12 px sous le pied (haut 563).
    expect(revealDelta(470, 575, 16, 563)).toBe(20);
  });
  it("remonte un bloc dont le haut (libellé) passe au-dessus de la carte", () => {
    expect(revealDelta(1, 105, 17, 563)).toBe(-24);
  });
  it("aligne en haut un bloc plus haut que la place disponible", () => {
    expect(revealDelta(300, 900, 16, 563)).toBe(276);
  });
});

// Exigences couvertes : KIO-04, V2-2 (réel de la revue de code du 12/12 sur a24b51ec : recentrage branché sur tout écran du kiosque).
describe("recentrage branché sur le cadre commun", () => {
  function mount(html: string) {
    document.body.innerHTML = html;
    const scrollBy = vi.fn();
    window.scrollBy = scrollBy as unknown as typeof window.scrollBy;
    return scrollBy;
  }
  it("trouve le pied collé du formulaire du champ, et rien hors d'un formulaire", () => {
    mount(
      '<form><div class="kiosk-field"><input id="a"></div><div data-reveal-foot id="f"></div></form><div class="field"><input id="b"></div>',
    );
    expect(footOf(document.getElementById("a")!)?.id).toBe("f");
    expect(footOf(document.getElementById("b")!)).toBeNull();
  });
  it("ne touche jamais au défilement d'un bouton (défilement natif gardé)", () => {
    const scrollBy = mount('<div class="field"><button id="b">OK</button></div>');
    const button = document.getElementById("b")!;
    button.getBoundingClientRect = () => ({ top: 5000, bottom: 5040 }) as DOMRect;
    revealFieldBlock(button, null);
    expect(scrollBy).not.toHaveBeenCalled();
  });
  it("ramène un champ sans bloc .kiosk-field (champ de recherche, e-mail) dans la fenêtre", () => {
    const scrollBy = mount('<div class="field" id="blk"><label>Hôte</label><input id="q"></div>');
    const block = document.getElementById("blk")!;
    block.getBoundingClientRect = () =>
      ({ top: window.innerHeight - 20, bottom: window.innerHeight + 40 }) as DOMRect;
    revealFieldBlock(document.getElementById("q")!, null);
    expect(scrollBy).toHaveBeenCalledWith({ top: 48, behavior: "instant" });
  });
});
