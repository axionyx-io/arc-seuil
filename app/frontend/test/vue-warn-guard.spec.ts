// Exigences couvertes : V2-21 (qualité de la suite, lot du 11/12, item 4). Témoin du garde vue-warn-guard.ts par le
// MÊME chemin que les vues : un écran qui injecte sans fournisseur produit « [Vue warn]: injection … not found », relevé ;
// le même écran monté avec son fournisseur n'en produit aucun. Le relevé est vidé ici (sinon le garde ferait échouer
// cet exemple, ce qui est son rôle ailleurs).
import { describe, expect, it } from "vitest";
import { defineComponent, h, inject } from "vue";
import { mount } from "@vue/test-utils";
import { takeVueWarnings } from "./vue-warn-guard";

const Screen = defineComponent({
  setup() {
    const value = inject<string>("seuil-temoin");
    return () => h("p", value ?? "rien");
  },
});

describe("garde des avertissements de Vue", () => {
  it("relève une injection sans fournisseur ; aucun relevé avec le fournisseur", () => {
    takeVueWarnings();
    mount(Screen, { global: { provide: { "seuil-temoin": "ok" } } }).unmount();
    expect(takeVueWarnings()).toEqual([]);
    mount(Screen).unmount();
    expect(takeVueWarnings()).toEqual(['[Vue warn]: injection "seuil-temoin" not found.']);
  });
});
