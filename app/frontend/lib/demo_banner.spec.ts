// Exigences couvertes : KIO-02 (langue choisie à la borne). Relecture du PDF du 28/11 (3.14, lot C).
import { describe, expect, it } from "vitest";
import { translateDemoBanner } from "./demo_banner";

describe("translateDemoBanner", () => {
  const root = () => {
    const div = document.createElement("div");
    div.innerHTML = `<div class="seuil-demo-banner" data-texts='{"fr":"DÉMONSTRATION — données fictives","en":"DEMONSTRATION — fictitious data"}'>DÉMONSTRATION — données fictives</div>`;
    return div;
  };

  it("suit la langue choisie, et garde le texte du serveur pour une langue sans texte", () => {
    const page = root();
    translateDemoBanner("en", page);
    expect(page.textContent).toBe("DEMONSTRATION — fictitious data");
    translateDemoBanner("it", page);
    expect(page.textContent).toBe("DEMONSTRATION — fictitious data");
    translateDemoBanner("fr", page);
    expect(page.textContent).toBe("DÉMONSTRATION — données fictives");
  });

  it("sans bandeau (hors démonstration) : rien", () => {
    expect(() => translateDemoBanner("en", document.createElement("div"))).not.toThrow();
  });
});
