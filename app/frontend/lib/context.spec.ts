import { describe, expect, it } from "vitest";
import { readContext } from "./context";

describe("readContext", () => {
  it("lit le JSON de data-context", () => {
    document.body.innerHTML = `<div id="kiosk" data-context='{"locale":"de","tenants":[]}'></div>`;
    expect(readContext<{ locale: string }>("kiosk").locale).toBe("de");
  });

  it("échoue clairement sans élément ou sans contexte", () => {
    document.body.innerHTML = `<div id="vide"></div>`;
    expect(() => readContext("absent")).toThrow(/introuvable/);
    expect(() => readContext("vide")).toThrow(/data-context/);
  });
});
