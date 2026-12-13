import { afterEach, describe, expect, it, vi } from "vitest";
import { firstStepsDismissed, firstStepsVisible, setFirstStepsVisible } from "@/lib/firstSteps";

describe("premiers pas (ADR-0027)", () => {
  afterEach(() => {
    localStorage.clear();
    vi.restoreAllMocks();
  });

  it("retient le masquage dans le navigateur et le rouvre à la demande", () => {
    expect(firstStepsDismissed()).toBe(false);
    setFirstStepsVisible(false);
    expect([
      firstStepsVisible.value,
      firstStepsDismissed(),
      localStorage.getItem("seuil.first_steps"),
    ]).toEqual([false, true, "dismissed"]);
    setFirstStepsVisible(true);
    expect([firstStepsVisible.value, firstStepsDismissed()]).toEqual([true, false]);
  });

  it("reste utilisable sans stockage (navigation privée) : le choix vaut pour la page", () => {
    vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new Error("SecurityError");
    });
    vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
      throw new Error("SecurityError");
    });
    expect(firstStepsDismissed()).toBe(false);
    setFirstStepsVisible(false);
    expect(firstStepsVisible.value).toBe(false);
  });
});
