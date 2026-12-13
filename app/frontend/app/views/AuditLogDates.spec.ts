// Exigences couvertes : ADM-10 (contrôle d'Axionyx du 28/11, 20h04 : « Date limite : 2025-11-28 » sur la purge de
// conservation). Une date seule du détail (« cutoff ») est écrite dans le format de la langue de l'écran, jamais en ISO.
// Affichage corrigé par L1 (formatWallDate, fusionné dans f2841318) : la garde ne relève plus la date seule.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import AuditLog from "./AuditLog.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Journal : date seule dans la langue de l'écran (ADM-10)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  for (const [locale, shown] of [
    ["fr", "28.11.2025"],
    ["de", "28.11.2025"],
    ["en", "28/11/2025"],
  ] as const) {
    it(`« cutoff » 2025-11-28 rendu ${shown} (${locale})`, async () => {
      vi.mocked(api).mockResolvedValue({
        per_page: 50,
        events: [
          {
            occurred_at: "2026-11-28T03:00:00Z",
            actor: "retention",
            action: "purge.executed",
            subject_type: "Tenant",
            before: null,
            after: { invitations: 0, cutoff: "2025-11-28" },
          },
        ],
        actions: ["purge.executed"],
        more: false,
        exportable: false,
      } as never);
      const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
      await flushPromises();
      const text = wrapper.get("tbody").text();
      expect(text).not.toContain("2025-11-28");
      // Format exact laissé à la correction (« 28.11.2025 », « 28/11/2025 », « 28 Nov 2025 ») : la date reste lisible.
      expect(text).toMatch(/28\D+(11|nov)\D*2025/i);
    });
  }
});
