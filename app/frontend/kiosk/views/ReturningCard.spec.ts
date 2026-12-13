// Exigences couvertes : KIO-04, V2-2 ; point 2 de la fiche V2 (Axionyx, validé : « afficher sa fiche contact plutôt que :
// C'est bien vous ? »), plan rév. 4. Une personne déjà venue, seule pour son adresse : sa fiche s'affiche directement
// (plus de « C'est bien vous ? ») ; civilité, prénom, nom, entreprise en clair et modifiables ; e-mail et téléphone
// jamais en valeur de champ (indication masquée seulement) ; une phrase dit que l'accueil vérifiera les corrections.
// « Ce n'est pas moi » et le retour à l'accueil (dont l'inactivité) vident la fiche ; aucune arrivée n'est envoyée.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Returning from "./Returning.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useKioskStore } from "@/kiosk/stores/kiosk";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const card = {
  fields: [
    { key: "salutation", label: "Civilité", value: "ms" },
    { key: "first_name", label: "Prénom", value: "Camille" },
    { key: "last_name", label: "Nom", value: "Exempla" },
    { key: "company", label: "Entreprise", value: "Exempla Conseil" },
    { key: "email", label: "E-mail", value: null, hint: "c•••@•••.ch" },
    { key: "phone", label: "Téléphone", value: null, hint: "•••• 53" },
  ],
};

function respond(candidates: object[]) {
  vi.mocked(api).mockImplementation(async (path: string) => {
    if (path === "/kiosk/returning") return { candidates } as never;
    if (path === "/kiosk/identification/confirm")
      return { kind: "returning", token: "jeton", greeting: {}, locale: null, card } as never;
    throw new Error(`appel inattendu ${path}`);
  });
}

async function mountReturning() {
  setActivePinia(createPinia());
  const wrapper = mount(Returning, { attachTo: document.body, global: { plugins: [createAppI18n("fr")] } });
  await wrapper.get("#returning-email").setValue("camille.exempla@exemple.ch");
  await wrapper.get("[data-testid='email-form']").trigger("submit");
  await flushPromises();
  return wrapper;
}

describe("Borne, « Je suis déjà venu·e » : la fiche du contact (point 2)", () => {
  it("une personne seule : la fiche s'affiche directement, valeurs en clair, e-mail et téléphone masqués", async () => {
    respond([{ ref: "r1", label: "Camille E.", kind: "returning" }]);
    const wrapper = await mountReturning();
    expect(wrapper.find("[data-testid='identity-confirm']").exists()).toBe(false);
    expect(wrapper.get("h1").text()).toBe("Votre fiche");
    const form = wrapper.get("[data-testid='returning-card']");
    expect((form.get("#card-last_name").element as HTMLInputElement).value).toBe("Exempla");
    expect((form.get("#card-company").element as HTMLInputElement).value).toBe("Exempla Conseil");
    expect((form.get("#card-email").element as HTMLInputElement).value).toBe("");
    expect((form.get("#card-phone").element as HTMLInputElement).value).toBe("");
    expect(form.get("[data-testid='card-hint-phone']").text()).toContain("•••• 53");
    expect(form.get("[data-testid='returning-card-review']").text()).toBe(
      "Vos corrections seront vérifiées par l'accueil avant d'être enregistrées sur votre fiche.",
    );
    wrapper.unmount();
  });

  it("Continuer : les valeurs (modifiées) partent dans la saisie ; un champ masqué vide n'est pas envoyé", async () => {
    respond([{ ref: "r1", label: "Camille E.", kind: "returning" }]);
    const wrapper = await mountReturning();
    await wrapper.get("#card-company").setValue("Globex SA");
    await wrapper.get("[data-testid='returning-card']").trigger("submit");
    const store = useKioskStore();
    expect(store.returningToken).toBe("jeton");
    expect(store.values).toMatchObject({ company: "Globex SA", last_name: "Exempla" });
    expect(store.values).not.toHaveProperty("email");
    expect(store.values).not.toHaveProperty("phone");
    wrapper.unmount();
  });

  it("« Ce n'est pas moi » et le retour à l'accueil vident la fiche ; aucune arrivée envoyée", async () => {
    respond([{ ref: "r1", label: "Camille E.", kind: "returning" }]);
    const wrapper = await mountReturning();
    const store = useKioskStore();
    await wrapper.get("[data-testid='returning-card-not-me']").trigger("click");
    expect(store.card).toBeNull();
    expect(store.screen).toBe("welcome");
    expect(vi.mocked(api).mock.calls.map(([path]) => path)).not.toContain("/kiosk/check_ins");
    store.startReturning("jeton", null, null, null, card, { company: "Globex SA" });
    store.home(); // inactivité : même retour à l'accueil
    expect(store.card).toBeNull();
    expect(store.values).toEqual({});
    wrapper.unmount();
  });

  it("rendez-vous du jour : « Est-ce bien vous ? » reste (aucune fiche avant le toucher)", async () => {
    respond([{ ref: "a1", label: "Camille E.", kind: "appointment" }]);
    const wrapper = await mountReturning();
    expect(wrapper.find("[data-testid='identity-confirm']").exists()).toBe(true);
    expect(wrapper.find("[data-testid='returning-card']").exists()).toBe(false);
    expect(vi.mocked(api).mock.calls.map(([path]) => path)).toEqual(["/kiosk/returning"]);
    wrapper.unmount();
  });
});
