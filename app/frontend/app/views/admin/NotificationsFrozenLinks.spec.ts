// Exigences couvertes : INT-03, NOT-02 : après un recalage du jeu de
// démonstration, un e-mail du jeu gelé d'une visite partie porte « Contenu du jeu gelé : liens expirés » dans « Envois »,
// dans la langue de l'écran ; une invitation remplacée par une réémise dit « Remplacé ». Affichage seul.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Notifications from "./Notifications.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const row = (extra: Record<string, unknown>) => ({
  template: "visitor_mailer.invitation",
  status: "sent",
  channel: "email",
  recipient: "p•••@visiteurs.example",
  attempts: 1,
  error: null,
  created_at: "2026-11-12T14:00:00Z",
  sent_at: "2026-11-12T14:00:01Z",
  simulated: false,
  ...extra,
});

describe("Envois : jeu gelé recalé", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  for (const [locale, expired, replaced] of [
    ["fr", "Contenu du jeu gelé : liens expirés", "Remplacé"],
    ["de", "Links abgelaufen", "Ersetzt"],
    ["en", "links expired", "Replaced"],
  ]) {
    it(`dit « liens expirés » pour une visite partie et « remplacé » pour une invitation réémise (${locale})`, async () => {
      vi.mocked(api).mockResolvedValue({
        notifications: [row({ frozen_links_expired: true }), row({ status: "replaced" }), row({})],
        page: 1,
        more: false,
        counts: {},
      } as never);
      const wrapper = mount(Notifications, { global: { plugins: [createAppI18n(locale)] } });
      await flushPromises();
      const notes = wrapper.findAll('[data-testid="frozen-links-expired"]');
      expect(notes).toHaveLength(1);
      expect(notes[0].text()).toContain(expired);
      expect(wrapper.find('tr[data-status="replaced"]').text()).toContain(replaced);
    });
  }
});
