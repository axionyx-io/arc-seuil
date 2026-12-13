// Exigences couvertes : WCAG 2.4.1 (contourner des blocs), regeste clavier G 07/12 M3.
import { afterEach, describe, expect, it } from "vitest";
import { followSkipLink } from "./skip_link";

describe("followSkipLink", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("pose le focus sur la cible sans changer l'adresse", () => {
    document.body.innerHTML = '<a href="#zone">Aller</a><section id="zone">Zone</section>';
    Element.prototype.scrollIntoView = () => {};
    const link = document.querySelector("a")!;
    link.addEventListener("click", followSkipLink);
    const before = location.hash;
    const event = new MouseEvent("click", { bubbles: true, cancelable: true });
    link.dispatchEvent(event);
    expect(event.defaultPrevented).toBe(true);
    expect(document.activeElement?.id).toBe("zone");
    expect(document.getElementById("zone")?.getAttribute("tabindex")).toBe("-1");
    expect(location.hash).toBe(before);
  });

  it("laisse faire le navigateur si la cible n'existe pas", () => {
    document.body.innerHTML = '<a href="#absent">Aller</a>';
    const link = document.querySelector("a")!;
    link.addEventListener("click", followSkipLink);
    const event = new MouseEvent("click", { bubbles: true, cancelable: true });
    link.dispatchEvent(event);
    expect(event.defaultPrevented).toBe(false);
  });
});
