// Exigences couvertes : ADM-01 (relecture d'Axionyx du 28/11 sur la démo : après avoir renommé l'entité en « Exemple Présenté SA » et
// enregistré, la barre du haut affichait encore l'ancien nom jusqu'au rechargement). Le nouveau nom s'affiche aussitôt.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import TenantSettings from "./TenantSettings.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const settings = (name: string) => ({
  public_id: "t1",
  name,
  colors: { primary: "#0b5a73" },
  locales: ["fr"],
  default_locale: "fr",
  privacy_text: {},
  supported_locales: ["fr", "de", "en"],
  intranet_visitor_names: false,
  photo_enabled: false,
  contractor_company_stats: false,
  two_factor_required: false,
});

describe("Entité : renommer met à jour l'en-tête aussitôt", () => {
  it("la session prend le nouveau nom après « Enregistrer »", async () => {
    const pinia = createPinia();
    setActivePinia(pinia);
    const session = useSessionStore();
    session.boot({
      tenant: { name: "Ancien nom SA", public_id: "t1" },
      user: { name: "A", login: "a" },
      permissions: ["settings.manage"],
      locale: "fr",
    } as never);
    vi.mocked(api)
      .mockResolvedValueOnce({ tenant: settings("Ancien nom SA") } as never)
      .mockResolvedValueOnce({ tenant: settings("Nouveau nom SA") } as never);
    const wrapper = mount(TenantSettings, { global: { plugins: [pinia, createAppI18n("fr")] } });
    await flushPromises();
    await wrapper.find("form").trigger("submit");
    await flushPromises();
    expect(session.tenant?.name).toBe("Nouveau nom SA");
    wrapper.unmount();
  });
});
