import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createAppI18n } from "@/lib/i18n";
import InvitationsPanel from "./InvitationsPanel.vue";

// VIS-15 (audit de recette du 17/11) : l'heure d'une invitation Outlook PROPOSÉE (pas encore de
// visite) s'affichait dans le fuseau du navigateur (09:00 en UTC pour 10:00 Europe/Zurich) ; elle suit le fuseau du
// site envoyé par le serveur. Les tests tournent en UTC (comme le navigateur du constat).
vi.mock("vue-router", () => ({ useRouter: () => ({ push: vi.fn() }) }));
vi.mock("@/lib/api", () => ({
  api: vi.fn(async () => ({
    invitations: [
      {
        id: "inv1",
        kind: "request",
        starts_at: "2026-11-18T09:00:00Z",
        duration_min: 60,
        time_zone: "Europe/Zurich",
        subject: "Revue de contrat",
        location: null,
        authenticated: true,
        received_at: "2026-11-17T08:00:00Z",
        visitors: [{ name: "Marie Curie", email: "marie@radium.example" }],
        visit: null,
      },
    ],
  })),
  errorMessage: () => "erreur",
}));

describe("InvitationsPanel : heure dans le fuseau du site (observation de l'audit)", () => {
  it("affiche l'heure proposée dans le fuseau du site, jamais dans celui du navigateur", async () => {
    expect(Intl.DateTimeFormat().resolvedOptions().timeZone).toBe("UTC");
    const wrapper = mount(InvitationsPanel, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    expect(wrapper.text()).toContain("10:00");
    expect(wrapper.text()).not.toContain("09:00");
  });
});
