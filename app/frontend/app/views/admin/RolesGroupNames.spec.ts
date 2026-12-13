// Exigences couvertes : ADM-09, INT-01 (ordre d'Axionyx du 28/11, lot C) : l'écran Rôles montrait
// chaque groupe de l'annuaire en nom distinctif brut (« cn=…,ou=…,dc=… »). La ligne dit le NOM du groupe (échappements
// LDAP décodés), dans sa casse d'origine (group_dn_display) ; le DN complet n'est que dans l'infobulle (title). La saisie
// d'une correspondance reste un DN, libre ou choisi parmi les groupes déjà connus de l'entité.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Roles from "./Roles.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const DN = "cn=accueil\\2c lausanne,ou=groups,dc=acme,dc=example";
const DN_DISPLAY = "CN=Accueil\\2C Lausanne,OU=Groups,DC=acme,DC=example";
const SECURITY_DN = "cn=s\\c3\\a9curit\\c3\\a9,ou=groups,dc=acme,dc=example";

function state() {
  return {
    roles: [
      {
        key: "admin",
        name: "Administrateur",
        name_i18n: {},
        built_in: true,
        permissions: [],
        users_count: 1,
      },
      { key: "security", name: "Sécurité", name_i18n: {}, built_in: true, permissions: [], users_count: 1 },
    ],
    assignments: [
      {
        user: {
          public_id: "u2",
          login: "c.rossi",
          name: "Chiara Rossi",
          active: true,
          locked: false,
          two_factor_resettable: false,
        },
        roles: [{ key: "security", source: "ad_group", group: SECURITY_DN }],
      },
    ],
    group_mappings: [
      { public_id: "m1", group_dn: DN, group_dn_display: DN_DISPLAY, role: "admin" },
      { public_id: "m2", group_dn: SECURITY_DN, group_dn_display: null, role: "security" },
    ],
    known_groups: [DN_DISPLAY, SECURITY_DN],
    permissions: [],
    grantable: [],
    me: "u1",
  };
}

async function mountRoles() {
  vi.mocked(api).mockResolvedValue(state() as never);
  const wrapper = mount(Roles, { global: { plugins: [createAppI18n("fr")], stubs: { SsoSettings: true } } });
  await flushPromises();
  return wrapper;
}

describe("Rôles › groupes de l'annuaire : nom lisible, DN en infobulle (ADM-09)", () => {
  it("la liste des correspondances montre le nom du groupe, jamais « cn= » ; le DN complet est dans title", async () => {
    const wrapper = await mountRoles();
    const list = wrapper.get("[data-testid='mapping-list']");
    expect(list.text()).not.toMatch(/cn=|ou=|dc=/i);
    const names = list.findAll("[data-testid='group-name']");
    expect(names.map((n) => n.text())).toEqual(["Accueil, Lausanne", "sécurité"]);
    expect(names.map((n) => n.attributes("title"))).toEqual([DN_DISPLAY, SECURITY_DN]);
    expect(list.text()).toContain("Administrateur");
  });

  it("une attribution reçue par un groupe nomme ce groupe (DN en infobulle)", async () => {
    const wrapper = await mountRoles();
    const row = wrapper.get("tr[data-login='c.rossi']");
    expect(row.text()).toContain("sécurité");
    expect(row.text()).not.toMatch(/cn=|dc=/i);
    expect(row.get("[data-testid='group-name']").attributes("title")).toBe(SECURITY_DN);
  });

  it("la saisie d'une correspondance envoie le DN tel quel (aucune transformation côté page)", async () => {
    const wrapper = await mountRoles();
    const typed = "CN=Portiers\\, Nuit,OU=Groups,DC=acme,DC=example";
    await wrapper.get("input[name='group_dn']").setValue(typed);
    await wrapper.get("select[name='mapping_role']").setValue("admin");
    await wrapper.get("[data-testid='mapping-form']").trigger("submit");
    await flushPromises();
    const call = vi.mocked(api).mock.calls.find(([url]) => url === "/app/admin/group_role_mappings");
    expect(JSON.parse(String(call?.[1]?.body))).toEqual({ group_dn: typed, role: "admin" });
  });

  it("propose les groupes déjà connus de l'entité : DN en valeur, nom en libellé, saisie libre gardée", async () => {
    const wrapper = await mountRoles();
    const input = wrapper.get("input[name='group_dn']");
    expect(input.attributes("list")).toBe("known-groups");
    const options = wrapper.findAll("datalist#known-groups option");
    expect(options.map((o) => o.attributes("value"))).toEqual([DN_DISPLAY, SECURITY_DN]);
    expect(options.map((o) => o.attributes("label"))).toEqual(["Accueil, Lausanne", "sécurité"]);
  });

  // Décision d'Axionyx du 28/11 12h46 : la liste ne montre que ce que l'entité possède déjà ; tout autre DN se saisit.
  // Une phrase d'aide visible le dit, sous le champ, associée par aria-describedby, en FR, DE et EN.
  it.each([
    ["fr", "Groupe absent ? Saisissez son nom complet (DN)."],
    ["de", "Gruppe nicht dabei? Geben Sie ihren vollständigen Namen (DN) ein."],
    ["en", "Group not listed? Enter its full name (DN)."],
  ])("dit sous le champ comment saisir un groupe absent de la liste (%s)", async (locale, text) => {
    vi.mocked(api).mockResolvedValue(state() as never);
    const wrapper = mount(Roles, {
      global: { plugins: [createAppI18n(locale)], stubs: { SsoSettings: true } },
    });
    await flushPromises();
    const input = wrapper.get("input[name='group_dn']");
    const id = input.attributes("aria-describedby");
    expect(id).toBeTruthy();
    const hint = wrapper.get(`[id='${id}']`);
    expect(hint.text()).toBe(text);
    expect(hint.classes()).not.toContain("visually-hidden");
  });
});
