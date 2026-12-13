import { describe, expect, it } from "vitest";
import { canDrop, moveBlock, stepBlock, type Zones } from "@/kiosk/layout/move";

// Point 17 (CDC E2) : déplacer un bloc d'une place à une autre, dans les zones du gabarit, sans jamais en perdre.
describe("déplacement d'un bloc de la mise en page", () => {
  const zones: Zones = {
    aside: ["logo", "title", "language"],
    main: ["actions"],
    footer: ["site_name", "privacy"],
  };
  const all = (z: Zones | null) =>
    Object.values(z ?? {})
      .flat()
      .sort();

  it("déplace dans une autre zone, à la place demandée, sans perdre ni dupliquer de bloc", () => {
    const next = moveBlock(zones, "language", "main", 0);
    expect(next).toEqual({
      aside: ["logo", "title"],
      main: ["language", "actions"],
      footer: ["site_name", "privacy"],
    });
    expect(all(next)).toEqual(all(zones));
    expect(zones.aside).toEqual(["logo", "title", "language"]); // entrée intacte
  });

  it("réordonne dans la même zone ; un dépôt à sa propre place est sans effet", () => {
    expect(moveBlock(zones, "language", "aside", 0)?.aside).toEqual(["language", "logo", "title"]);
    expect(moveBlock(zones, "title", "aside", 1)).toBeNull();
  });

  it("refuse une zone pleine (plafonds du serveur) et un bloc inconnu", () => {
    const full: Zones = { ...zones, footer: ["site_name", "privacy", "clock"] };
    expect(canDrop(full, "language", "footer")).toBe(false);
    expect(moveBlock(full, "language", "footer", 0)).toBeNull();
    expect(canDrop(full, "privacy", "footer")).toBe(true); // dans sa propre zone : toujours permis
    expect(moveBlock(zones, "absent", "main", 0)).toBeNull();
  });

  it("au clavier : une place plus haut ou plus bas, puis la zone voisine", () => {
    expect(stepBlock(zones, "title", -1)?.aside).toEqual(["title", "logo", "language"]);
    expect(stepBlock(zones, "language", 1)).toMatchObject({
      aside: ["logo", "title"],
      main: ["language", "actions"],
    });
    expect(stepBlock(zones, "actions", -1)).toMatchObject({
      aside: ["logo", "title", "language", "actions"],
      main: [],
    });
    expect(stepBlock(zones, "logo", -1)).toBeNull();
    expect(stepBlock(zones, "privacy", 1)).toBeNull();
  });
});
