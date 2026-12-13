// Exigences couvertes : VIS-10, ADM-10, V2-9. 2e geste du correctif « carnet personnel » (02/12, décision 02h58) : après
// l'enregistrement ou l'effacement du téléphone d'une fiche, un message de confirmation s'affiche À L'ENDROIT DU CLIC,
// dans une zone role="status" (aria-live), en FR, DE et EN.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import Visitors from "./Visitors.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const contact = {
  public_id: "c1",
  first_name: "Marie",
  last_name: "Curie",
  company: null,
  email: null,
  phone_masked: "+41 •• ••• •• 00",
  can_edit_phone: true,
  book: "shared",
  owner: null,
  sms_consent_active: false,
  sms: { reminders_at: null, withdrawn_at: null, visits: [] },
};

async function mountVisitors(locale: string) {
  setActivePinia(createPinia());
  useSessionStore().boot({ permissions: ["visits.create_any"], time_zone: "Europe/Zurich" } as never);
  vi.mocked(api).mockImplementation(async (_path: string, options?: RequestInit) => {
    if (options?.method === "PATCH") {
      const erase = JSON.parse(String(options.body ?? "{}")).visitor?.erase === true;
      return { visitor: { ...contact, phone_masked: erase ? null : "+41 •• ••• •• 21" } } as never;
    }
    return structuredClone({ visitors: [contact], more: false, per_page: 20, total: 1 }) as never;
  });
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
  });
  const wrapper = mount(Visitors, {
    attachTo: document.body,
    global: { plugins: [createAppI18n(locale), router] },
  });
  await flushPromises();
  return wrapper;
}

describe("Carnet : confirmation après l'enregistrement du téléphone", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    ["fr", "Téléphone enregistré", "Numéro effacé"],
    ["de", "Telefon gespeichert", "Nummer gelöscht"],
    ["en", "Phone saved", "Number erased"],
  ])("%s", async (locale, saved, erased) => {
    const wrapper = await mountVisitors(locale);
    await wrapper.get("[data-action='edit-phone']").trigger("click");
    await wrapper.get("[data-testid='phone-form'] input").setValue("079 765 43 21");
    await wrapper.get("[data-testid='phone-form']").trigger("submit");
    await flushPromises();
    expect(wrapper.get("[role='status'][data-testid='action-feedback']").text()).toContain(saved);
    await wrapper.get("[data-action='erase-phone']").trigger("click");
    await wrapper.get("[data-action='confirm-erase-phone']").trigger("click");
    await flushPromises();
    expect(wrapper.get("[role='status'][data-testid='action-feedback']").text()).toContain(erased);
    wrapper.unmount();
  });
});
