// Exigences couvertes : ADM-04, ADM-14, V2-14 (E5, contrôle M2 « sans perte ») — l'écran suivant de la tablette passe
// par le chemin du parcours servi (pathFor) sans changer un seul écran : copie figée de l'ancien getter `flow`
// (aceac63a, kiosk.ts l.117-131) comparée au nouveau, pour chaque type par défaut (épreuves legacy_*.json, documents
// produits par Journey::Legacy côté serveur) et un parcours complet à règles, sur toutes les combinaisons des 7 filtres :
// pré-annoncé, écrans réservés, photo de l'entité, règles (réponses), écrans différés et déverrouillés, écrans
// disponibles, formulaire avec ou sans champ personnalisé ; parcours servi (`journey`) ou repli flow + flow_rules.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createPinia, setActivePinia } from "pinia";
import { DEFERRED_SCREENS, SKIPPED_SCREENS, useKioskStore, type FieldValue } from "./kiosk";
import { legacyJourney, type JourneyDocument } from "@/lib/journey";
import type { FlowRule } from "@/lib/flowRules";
import type { KioskContext, KioskFacts, KioskField, KioskVisitorType } from "@/kiosk/types";
import kioskReturning from "../../../../spec/fixtures/journeys/kiosk_returning.json";

interface Fixture {
  description: string;
  legacy?: { flow: string[]; flow_rules: FlowRule[] };
  document: JourneyDocument;
}

const fixtures = import.meta.glob<Fixture>("../../../../spec/fixtures/journeys/legacy_*.json", {
  eager: true,
  import: "default",
});

// Copie FIGÉE de l'ancien getter (aceac63a), constantes et état passés en paramètres.
function oldFlow(args: {
  type: KioskVisitorType | null;
  values: Record<string, FieldValue>;
  announced: boolean;
  photoEnabled: boolean;
  unlocked: string[];
  availableScreens: string[];
  skippedConst: string[];
  deferredConst: string[];
}): string[] {
  const { type, values, announced } = args;
  const skipped = new Set(
    (type?.flow_rules ?? [])
      .filter((r) => r.field in values && values[r.field] === r.equals)
      .map((r) => r.skip),
  );
  return (type?.flow ?? []).filter(
    (s) =>
      (!announced || ["policy", "tasks", "safety", "summary"].includes(s)) &&
      !args.skippedConst.includes(s) &&
      (s !== "photo" || args.photoEnabled === true) &&
      !skipped.has(s) &&
      (announced || !args.deferredConst.includes(s) || args.unlocked.includes(s)) &&
      (args.availableScreens.length === 0 || args.availableScreens.includes(s)) &&
      (s !== "form" || type!.fields.some((f) => !f.standard)),
  );
}

const standard: KioskField = {
  key: "last_name",
  kind: "text",
  required: true,
  standard: true,
  label_i18n: { fr: "Nom" },
  options: [],
};
const custom = (key: string, kind: KioskField["kind"], options: string[] = []): KioskField => ({
  key,
  kind,
  required: false,
  standard: false,
  label_i18n: { fr: key },
  options: options.map((value) => ({ value, label_i18n: { fr: value } })),
});

// Parcours complet à règles (toutes les étapes, règles sur oui/non et liste, plusieurs règles sur un même écran).
const full = {
  flow: ["identity", "host", "form", "photo", "policy", "tasks", "safety", "summary"],
  flow_rules: [
    { skip: "photo", field: "ateliers", equals: false },
    { skip: "policy", field: "accompagne", equals: true },
    { skip: "policy", field: "motif", equals: "livraison" },
    { skip: "tasks", field: "motif", equals: "audit" },
    { skip: "safety", field: "accompagne", equals: true },
  ] as FlowRule[],
};

interface Case {
  name: string;
  flow: string[];
  rules: FlowRule[];
  document: JourneyDocument;
}

const cases: Case[] = [
  ...Object.entries(fixtures)
    .filter(([, f]) => f.legacy)
    .map(([file, f]) => ({
      name: file.split("/").pop()!,
      flow: f.legacy!.flow,
      rules: f.legacy!.flow_rules,
      document: f.document,
    })),
  {
    name: "parcours complet à règles",
    flow: full.flow,
    rules: full.flow_rules,
    document: legacyJourney(full.flow, full.flow_rules),
  },
];

function fieldsFor(rules: FlowRule[], withCustom: boolean): KioskField[] {
  if (!withCustom) return [standard];
  const keys = [...new Set(rules.map((r) => r.field))];
  const extra = keys.map((key) => {
    const values = rules.filter((r) => r.field === key).map((r) => r.equals);
    return typeof values[0] === "boolean"
      ? custom(key, "boolean")
      : custom(key, "list", [...new Set(values as string[]), "autre"]);
  });
  return [standard, ...(extra.length ? extra : [custom("remarque", "text")])];
}

// Réponses : chaque champ cité absent, à chacune des valeurs des règles, ou à une autre valeur.
function answerSets(rules: FlowRule[]): Record<string, FieldValue>[] {
  const keys = [...new Set(rules.map((r) => r.field))];
  let sets: Record<string, FieldValue>[] = [{}];
  for (const key of keys) {
    const values = [...new Set(rules.filter((r) => r.field === key).map((r) => r.equals))];
    const others: FieldValue[] =
      typeof values[0] === "boolean" ? [true, false] : [...(values as string[]), "autre"];
    sets = sets.flatMap((set) => [set, ...others.map((v) => ({ ...set, [key]: v }))]);
  }
  return sets;
}

const bools = [false, true];
const unlockedSets = [[], ["policy", "safety"]];
const availableSets = [[], ["identity", "host", "form", "policy", "summary"]];
const skippedConsts = [[], ["photo"]];
const deferredConsts = [[], ["policy", "safety"]];

function context(type: KioskVisitorType, photoEnabled: boolean): KioskContext {
  return {
    kiosk: { public_id: "k1", name: "Tablette hall" },
    site: { public_id: "s1", name: "Hall", time_zone: "Europe/Zurich" },
    tenants: [
      {
        public_id: "acme",
        name: "Acme SA",
        colors: null,
        locales: ["fr", "de", "en"],
        default_locale: "fr",
        photo_enabled: photoEnabled,
        visitor_types: [type],
      },
    ],
    locale: "fr",
  } as KioskContext;
}

function setConst(target: string[], values: string[]) {
  target.splice(0, target.length, ...values);
}

describe("flow de la tablette : chemin du parcours servi, sans perte (E5)", () => {
  beforeEach(() => setActivePinia(createPinia()));
  afterEach(() => {
    setConst(SKIPPED_SCREENS, []);
    setConst(DEFERRED_SCREENS, []);
  });

  it("le repli flow + flow_rules donne le document de Journey::Legacy, nœud pour nœud (épreuves legacy_*.json)", () => {
    const legacy = Object.values(fixtures).filter((f) => f.legacy);
    expect(legacy.length).toBeGreaterThanOrEqual(6);
    for (const f of legacy) expect(legacyJourney(f.legacy!.flow, f.legacy!.flow_rules)).toEqual(f.document);
  });

  for (const c of cases) {
    it(`${c.name} : mêmes écrans que l'ancien getter pour toutes les combinaisons`, () => {
      let compared = 0;
      for (const served of bools)
        for (const withCustom of bools)
          for (const photoEnabled of bools)
            for (const announced of bools)
              for (const unlocked of unlockedSets)
                for (const available of availableSets)
                  for (const skippedConst of skippedConsts)
                    for (const deferredConst of deferredConsts)
                      for (const values of answerSets(c.rules)) {
                        const type: KioskVisitorType = {
                          public_id: "t1",
                          key: "t1",
                          name_i18n: { fr: "Type" },
                          flow: c.flow,
                          flow_rules: c.rules,
                          fields: fieldsFor(c.rules, withCustom),
                          ...(served ? { journey: c.document } : {}),
                        };
                        setConst(SKIPPED_SCREENS, skippedConst);
                        setConst(DEFERRED_SCREENS, deferredConst);
                        const store = useKioskStore();
                        store.boot(context(type, photoEnabled));
                        store.tenantId = "acme";
                        store.typeId = "t1";
                        store.action = announced ? "announced" : "unannounced";
                        store.values = values;
                        store.unlocked = unlocked;
                        store.availableScreens = available;
                        const expected = oldFlow({
                          type,
                          values,
                          announced,
                          photoEnabled,
                          unlocked,
                          availableScreens: available,
                          skippedConst,
                          deferredConst,
                        });
                        expect(
                          store.flow,
                          JSON.stringify({
                            served,
                            withCustom,
                            photoEnabled,
                            announced,
                            unlocked,
                            available,
                            skippedConst,
                            deferredConst,
                            values,
                          }),
                        ).toEqual(expected);
                        compared += 1;
                      }
      expect(compared).toBeGreaterThanOrEqual(256);
    });
  }

  it("règlement dû signalé par le serveur : remis avant le récapitulatif sur une voie qui l'évite (Q3)", () => {
    const type: KioskVisitorType = {
      public_id: "t1",
      key: "t1",
      name_i18n: { fr: "Type" },
      flow: full.flow,
      flow_rules: full.flow_rules,
      fields: fieldsFor(full.flow_rules, true),
      journey: legacyJourney(full.flow, full.flow_rules),
    };
    const store = useKioskStore();
    store.boot(context(type, false));
    store.tenantId = "acme";
    store.typeId = "t1";
    store.action = "unannounced";
    store.values = { accompagne: true, ateliers: false, motif: "autre" };
    expect(store.flow).toEqual(["identity", "host", "form", "tasks", "summary"]);
    store.errors = { signature: "required" };
    expect(store.goToFirstError()).toBe(true);
    expect(store.flow).toEqual(["identity", "host", "form", "tasks", "policy", "summary"]);
    expect(store.screen).toBe("policy");
    store.home();
    expect(store.policyDue).toBe(false);
  });

  // Même document, même contexte, même chemin que le serveur (spec/requests/kiosk/journey_facts_spec.rb).
  for (const example of kioskReturning.cases) {
    it(`faits servis par le serveur, ${example.scenario} : même chemin que l'épreuve commune`, () => {
      const type: KioskVisitorType = {
        public_id: "t1",
        key: "t1",
        name_i18n: { fr: "Type" },
        flow: ["identity", "host", "form", "policy", "tasks", "summary"],
        fields: [standard, custom("remarque", "text")],
        journey: kioskReturning.document as JourneyDocument,
      };
      const store = useKioskStore();
      store.boot(context(type, false));
      store.tenantId = "acme";
      store.typeId = "t1";
      store.action = "unannounced";
      store.facts = example.context.facts as KioskFacts;
      expect(store.flow).toEqual(example.path);
      store.home();
      expect(store.facts).toBeNull();
    });
  }

  function walkIn(): ReturnType<typeof useKioskStore> {
    const type: KioskVisitorType = {
      public_id: "t1",
      key: "t1",
      name_i18n: { fr: "Type" },
      flow: ["identity", "host", "form", "policy", "tasks", "summary"],
      fields: [standard, custom("remarque", "text")],
      journey: kioskReturning.document as JourneyDocument,
    };
    const store = useKioskStore();
    store.boot(context(type, false));
    store.tenantId = "acme";
    store.typeId = "t1";
    store.action = "unannounced";
    return store;
  }

  it("garde les faits rendus par presence_check (type envoyé) et joue le chemin « déjà venu »", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValue(
        new Response(JSON.stringify({ facts: { returning: true, policy_due: false } }), { status: 200 }),
      );
    vi.stubGlobal("fetch", fetchMock);
    const store = walkIn();
    expect(await store.presenceCheck()).toBe(true);
    expect(JSON.parse(String(fetchMock.mock.calls[0][1].body)).visitor_type).toBe("t1");
    expect(store.flow).toEqual(["identity", "host", "form", "summary"]);
    vi.unstubAllGlobals();
  });

  it("réponse /kiosk/policies marquée config_stale : configuration relue au retour à l'accueil", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValue(new Response(JSON.stringify({ policies: [], config_stale: true }), { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    const store = walkIn();
    expect(store.configStale).toBe(false);
    await store.loadPolicies();
    expect(store.configStale).toBe(true);
    vi.unstubAllGlobals();
  });
});
