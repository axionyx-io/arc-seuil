// Exigences couvertes : ADM-13, V2 point 15. Contrôle à l'écran du 02/12 : E-M3 aucune syntaxe
// « {{…}} » à l'écran (les données passent par les pastilles du menu « Données ») ; E-M2 l'objet par défaut RÉEL est
// montré quand l'entité n'en a pas écrit.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import EmailTemplates from "./EmailTemplates.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { testRouter } from "@/test/router";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("E-mails : données en pastilles, objet par défaut montré", () => {
  it("n'affiche aucune variable brute et montre l'objet par défaut réel", async () => {
    vi.mocked(api).mockImplementation(async (path: string) => {
      if (path === "/app/admin/email_templates/preview")
        return { default_subject: "Invitation : rendez-vous chez Acme SA" } as never;
      return {
        templates: ["visitor_mailer.invitation"],
        locales: ["fr"],
        variables: ["visitor.first_name", "visitor.name", "host.name"],
        items: [],
      } as never;
    });
    const wrapper = mount(EmailTemplates, {
      attachTo: document.body,
      global: { plugins: [testRouter(), createAppI18n("fr")] },
    });
    await flushPromises();
    expect(wrapper.text()).not.toContain("{{");
    expect(wrapper.find("[data-testid='email-variables']").exists()).toBe(false);
    expect(wrapper.get("[data-testid='email-default-subject']").text()).toContain(
      "Invitation : rendez-vous chez Acme SA",
    );
    expect(vi.mocked(api)).toHaveBeenCalledWith(
      "/app/admin/email_templates/preview",
      expect.objectContaining({
        body: JSON.stringify({ email_template: { template: "visitor_mailer.invitation", locale: "fr" } }),
      }),
    );
    wrapper.unmount();
  });
});
