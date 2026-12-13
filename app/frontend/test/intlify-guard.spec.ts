// Exigences couvertes : V2-21 (qualité de la suite, lot du 11/12, item 3). Témoin du garde intlify-guard.ts par le
// MÊME chemin que les vues : t() d'une instance createAppI18n sur une clé absente est relevé ; une clé présente ne
// l'est pas. Le relevé est vidé ici, sinon le garde ferait échouer cet exemple (c'est son rôle ailleurs).
import { describe, expect, it } from "vitest";
import { createAppI18n } from "@/lib/i18n";
import { takeMissingIntlifyKeys } from "./intlify-guard";

describe("garde des clés de traduction introuvables", () => {
  it("relève une clé absente, dans chaque langue demandée ; ignore une clé présente", () => {
    takeMissingIntlifyKeys();
    // Signature simple : le type générique de t() sur tout le catalogue dépasse la profondeur de vue-tsc (TS2589).
    const { t } = (createAppI18n("de") as unknown as { global: { t: (key: string) => string } }).global;
    expect(t("app.webhooks.event_names.check_in_arrived")).not.toBe(
      "app.webhooks.event_names.check_in_arrived",
    );
    expect(takeMissingIntlifyKeys()).toEqual([]);
    t("app.webhooks.event_names.visit_arrived");
    expect(takeMissingIntlifyKeys()).toEqual([
      "app.webhooks.event_names.visit_arrived (de)",
      "app.webhooks.event_names.visit_arrived (fr)",
    ]);
  });
});
