// Exigences couvertes : V2 point 16, CDC de la V2 §16 P3. Le rapport de la réconciliation dit « 100 % du texte repris » quand
// rien n'est perdu : signes de mise en page retirés à dessein (marqueurs de liste, tirets de coupure) hors du compte
// (geste du 08/12 04h05 : « 99 % » affiché sur le règlement intérieur, banc pourtant à 100 %).
import { describe, expect, it } from "vitest";
import { readdirSync } from "node:fs";
import { importFixture } from "./bench.spec";
import { textShare, toDoc } from "./document";

const FIXTURES = readdirSync("spec/fixtures/pdf_import")
  .filter((f) => /^(0|1)\d_.*\.pdf$/.test(f))
  .map((f) => f.replace(/\.pdf$/, ""));

describe("part du texte reprise, affichée dans le rapport", () => {
  // sh-m3 (revue de code) : le taux n'est pas embelli ; une lettre perdue le fait tomber sous 100 %.
  it("une lettre perdue → moins de 100 %", async () => {
    const r = await importFixture("10_reglement_interieur");
    const lost = r.html.replace("Acme SA", "Acm SA");
    expect(lost).not.toBe(r.html);
    const share = textShare(toDoc(lost, "long"), r.report.sourceChars - r.report.marks);
    expect(Math.floor(share * 100)).toBeLessThan(100);
  });

  it.each(FIXTURES)("%s : 100 % (moins de 100 % s'il a du texte écarté)", async (name) => {
    const r = await importFixture(name);
    const doc = toDoc(r.html, "long");
    const share = Math.floor(textShare(doc, r.report.sourceChars - r.report.marks) * 100);
    if (r.report.zones.some((z) => z.kind === "hidden_text" || z.kind === "watermark"))
      expect(share, name).toBeLessThan(100);
    else expect(share, name).toBe(100);
  });
});
