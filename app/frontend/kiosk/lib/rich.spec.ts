import { describe, expect, it } from "vitest";
import { inlineRich } from "@/kiosk/lib/rich";

// V2 point 15 : HTML du rendu serveur mis en ligne (titre, phrase), mise en forme gardée.
describe("inlineRich", () => {
  it("met les paragraphes bout à bout, garde gras et classes", () => {
    expect(
      inlineRich(
        '<div class="rt"><p><strong>Bien</strong>venue</p><p class="rt-a-center">au siège</p></div>',
      ),
    ).toBe('<span class="rt rt-inline"><strong>Bien</strong>venue<br>au siège</span>');
  });

  it("rien à montrer : null (le texte brut ou le texte par défaut s'affiche)", () => {
    expect(inlineRich(null)).toBeNull();
    expect(inlineRich("")).toBeNull();
    expect(inlineRich('<div class="rt"></div>')).toBeNull();
  });
});
