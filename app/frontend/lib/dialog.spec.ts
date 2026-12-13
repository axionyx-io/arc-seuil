// Décision 23h37 : openDialog remet returnValue à "" avant chaque ouverture (WebKit et Firefox le gardent).
import { describe, expect, it, vi } from "vitest";
import { openDialog } from "./dialog";

describe("openDialog", () => {
  it("efface la valeur de la fermeture précédente avant d'ouvrir", () => {
    const dialog = document.createElement("dialog");
    dialog.showModal = vi.fn(function (this: HTMLDialogElement) {
      expect(this.returnValue).toBe("");
    });
    dialog.returnValue = "ok";
    openDialog(dialog);
    expect(dialog.showModal).toHaveBeenCalledOnce();
    expect(dialog.returnValue).toBe("");
    expect(() => openDialog(null)).not.toThrow();
  });
});
