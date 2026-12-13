// Exigences couvertes : ADM-09, §7.5 (tour du CDC du 28/11, lot B) : dans « Attributions », le bouton « Réinitialiser la
// double authentification » était collé à l'identifiant (« (audit.admin)Réinitialiser… ») ; les actions de la ligne sont
// posées à part, sous le nom, dans un groupe qui passe à la ligne (390 px compris).
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Roles from "./Roles.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Rôles › Attributions : actions séparées de l'identifiant (ADM-09)", () => {
  it("l'identifiant, l'étiquette « compte verrouillé » et les boutons ne se touchent pas : groupe d'actions à part", async () => {
    vi.mocked(api).mockResolvedValue({
      roles: [
        {
          key: "admin",
          name: "Administrateur",
          name_i18n: {},
          built_in: true,
          permissions: [],
          users_count: 1,
        },
      ],
      assignments: [
        {
          user: {
            public_id: "u2",
            login: "audit.admin",
            name: "Audit Admin",
            active: true,
            locked: true,
            two_factor_resettable: true,
          },
          roles: [{ key: "admin", source: "manual", group: null }],
        },
      ],
      group_mappings: [],
      permissions: [],
      grantable: [],
      me: "u1",
    } as never);
    const wrapper = mount(Roles, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")], stubs: { SsoSettings: true } },
    });
    await flushPromises();
    const cell = wrapper.get("tr[data-login='audit.admin'] td");
    // L'identifiant ne touche ni une étiquette ni un bouton : rien ne le suit sur sa ligne.
    expect(cell.get(".muted").element.nextElementSibling).toBeNull();
    const actions = cell.get("[data-testid='assignment-actions']");
    expect(actions.element.tagName).toBe("DIV");
    expect(actions.find("[data-testid='locked']").exists()).toBe(true);
    expect(actions.find("[data-testid='reset-two-factor']").exists()).toBe(true);
    expect(actions.findAll("button")).toHaveLength(2); // débloquer et réinitialiser
    wrapper.unmount();
  });
});
