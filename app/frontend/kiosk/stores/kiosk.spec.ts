import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createPinia, setActivePinia } from "pinia";
import { INACTIVITY_SECONDS, useKioskStore } from "./kiosk";
import type { KioskContext, KioskVisitorType } from "@/kiosk/types";

const visitor: KioskVisitorType = {
  public_id: "t-visitor",
  key: "visitor",
  name_i18n: { fr: "Visiteur" },
  flow: ["identity", "host", "photo", "policy", "summary"],
  fields: [
    {
      key: "last_name",
      kind: "text",
      required: true,
      standard: true,
      label_i18n: { fr: "Nom" },
      options: [],
    },
  ],
};
const delivery: KioskVisitorType = {
  ...visitor,
  public_id: "t-delivery",
  key: "delivery",
  flow: ["identity", "host", "summary"],
};

const shared: KioskContext = {
  kiosk: { public_id: "k1", name: "Tablette hall" },
  site: { public_id: "s1", name: "Hall commun", time_zone: "Europe/Zurich" },
  tenants: [
    {
      public_id: "acme",
      name: "Acme SA",
      colors: { primary: "#1f4e79" },
      locales: ["fr", "de", "en"],
      default_locale: "fr",
      theme: { colors: { primary: "#7a1f3d" }, texts: {}, assets: {} },
      visitor_types: [visitor, delivery],
    },
    {
      public_id: "globex",
      name: "Globex SA",
      colors: null,
      locales: ["de"],
      default_locale: "de",
      visitor_types: [delivery],
    },
  ],
  locale: "fr",
};

describe("kiosk store (KIO-01, KIO-02, KIO-08, ADM-04)", () => {
  beforeEach(() => setActivePinia(createPinia()));

  // Exigences couvertes : KIO-13 (le visiteur sans rendez-vous est renvoyé vers l'accueil), ADM-14.
  it("refuse l'enregistrement sans rendez-vous en mode « visiteurs attendus uniquement » (KIO-13)", () => {
    const store = useKioskStore();
    store.boot({ ...shared, tenants: [{ ...shared.tenants[0], expected_only: true }] });
    expect(() => store.chooseAction("unannounced")).toThrow();
    store.chooseAction("announced");
    expect(store.screen).toBe("expected");
  });

  it("saute l'écran que la réponse fait sauter, et le rend si la réponse change (ADM-14)", () => {
    const store = useKioskStore();
    const ruled = {
      ...visitor,
      flow: ["identity", "host", "tasks", "summary"],
      flow_rules: [{ skip: "tasks", field: "accompagne", equals: true }],
    };
    store.boot({ ...shared, tenants: [{ ...shared.tenants[0], visitor_types: [ruled] }] });
    store.chooseAction("unannounced");
    store.setValue("accompagne", true);
    expect(store.flow).not.toContain("tasks");
    store.setValue("accompagne", false);
    expect(store.flow).toContain("tasks");
  });

  it("demande l'entité sur un accueil partagé et la déduit sinon", () => {
    const store = useKioskStore();
    store.boot(shared);
    expect(store.sharedReception).toBe(true);
    expect(store.tenant).toBeNull();
    store.chooseTenant("globex");
    expect(store.tenant?.name).toBe("Globex SA");
    expect(store.locale).toBe("de"); // langue non proposée par Globex → sa langue par défaut
    const single = useKioskStore();
    single.boot({ ...shared, tenants: [shared.tenants[0]] });
    expect(single.sharedReception).toBe(false);
    expect(single.tenant?.name).toBe("Acme SA");
    expect(single.theme?.colors.primary).toBe("#7a1f3d");
  });

  it("refuse une entité étrangère au site et une action sans entité", () => {
    const store = useKioskStore();
    store.boot(shared);
    expect(() => store.chooseTenant("initech")).toThrow(/inconnue/);
    expect(() => store.chooseAction("unannounced")).toThrow(/non choisie/);
  });

  it("suit le parcours du type choisi, saute l'écran photo, revient en arrière puis à l'accueil", () => {
    const store = useKioskStore();
    store.boot(shared);
    store.chooseTenant("acme");
    store.chooseAction("unannounced");
    expect(store.screen).toBe("type");
    store.chooseType("t-visitor");
    // Règlement à sa place dans le parcours réglé, même sans rendez-vous (audit neutre du 26/11).
    expect(store.flow).toEqual(["identity", "host", "policy", "summary"]);
    expect(store.screen).toBe("identity");
    store.next();
    store.errors = { signature: "Merci de signer dans le cadre." };
    expect(store.goToFirstError()).toBe(true);
    expect(store.screen).toBe("policy");
    store.back();
    expect(store.screen).toBe("host");
    store.back();
    store.back();
    expect(store.screen).toBe("type");
    store.back();
    expect(store.screen).toBe("welcome");
    expect(() => store.chooseType("inconnu")).toThrow(/inconnu/);
  });

  it("choisit le type d'office quand l'entité n'en propose qu'un, et revient à l'accueil après le dernier écran", () => {
    const store = useKioskStore();
    store.boot(shared);
    store.chooseTenant("globex");
    store.chooseAction("unannounced");
    expect(store.screen).toBe("identity");
    store.next();
    store.next();
    expect(store.screen).toBe("summary");
    store.next();
    expect([store.screen, store.tenant]).toEqual(["welcome", null]);
  });

  it("remonte l'accueil en haut de page à chaque retour (audit neutre du 26/11)", () => {
    const scroll = vi.spyOn(window, "scrollTo").mockImplementation(() => undefined);
    const store = useKioskStore();
    store.boot(shared);
    scroll.mockClear();
    store.home();
    expect(scroll).toHaveBeenCalledWith({ top: 0, left: 0 });
    scroll.mockRestore();
  });

  // V2-5 : un seul minuteur invisible de 5 min d'inactivité (KIO-08 : 60 s avant la V2).
  it("revient à l'accueil après 5 min d'inactivité, pas avant, et efface le choix", () => {
    vi.useFakeTimers();
    const store = useKioskStore();
    store.boot(shared);
    store.chooseTenant("acme");
    store.setLocale("en");
    store.chooseAction("unannounced");
    expect(INACTIVITY_SECONDS).toBe(300);
    vi.advanceTimersByTime(299_000);
    expect(store.inactive()).toBe(false);
    vi.advanceTimersByTime(1_001);
    expect(store.inactive()).toBe(true);
    expect(store.secondsUntilReset).toBe(0);
    store.reset();
    expect([store.tenant, store.locale, store.screen, store.action, store.typeId]).toEqual([
      null,
      "fr",
      "welcome",
      null,
      null,
    ]);
    vi.useRealTimers();
  });
  describe("arrivée sans rendez-vous (KIO-04)", () => {
    afterEach(() => vi.unstubAllGlobals());
    function onIdentity() {
      const store = useKioskStore();
      store.registerScreens(["welcome", "type", "identity", "host", "summary"]);
      store.boot({ ...shared, tenants: [shared.tenants[0]] });
      store.chooseAction("unannounced");
      store.chooseType("t-visitor");
      return store;
    }

    // URG-01, REC-05 : personne déjà présente refusée dès l'identité, même message.
    it("refuse dès l'écran d'identité une personne déjà présente, sans passer à l'hôte", async () => {
      const fetchMock = vi.fn().mockResolvedValue(
        new Response(JSON.stringify({ error: "already_present", fields: { _base: "already_present" } }), {
          status: 409,
        }),
      );
      vi.stubGlobal("fetch", fetchMock);
      const store = onIdentity();
      store.setValue("last_name", "Curie");
      await store.advance();
      expect(store.screen).toBe("identity");
      expect(store.errors).toEqual({ _base: "already_present" });
      expect(String(fetchMock.mock.calls[0][0])).toContain("/kiosk/presence_check");
      vi.unstubAllGlobals();
    });

    it("saute les écrans absents et enregistre l'arrivée en une requête au passage vers le récapitulatif", async () => {
      const result = {
        check_in: { public_id: "c1" },
        host: { name: "David Favre", notified: true },
        waiting_area: null,
        instructions: null,
        departure_qr: "data:image/svg+xml;base64,",
        preview: false,
      };
      const fetchMock = vi
        .fn()
        .mockImplementation(async () => new Response(JSON.stringify(result), { status: 201 }));
      vi.stubGlobal("fetch", fetchMock);
      const store = onIdentity();
      expect(store.flow).toEqual(["identity", "host", "summary"]); // politique (branche 9) absente
      store.setValue("last_name", "Curie");
      await store.advance();
      store.chooseHost({ id: "jeton-hote", name: "David Favre" });
      await store.advance();
      expect(store.screen).toBe("summary");
      const arrival = fetchMock.mock.calls.find((call) => String(call[0]).includes("/kiosk/check_ins"))!;
      expect(JSON.parse(arrival[1].body)).toEqual({
        tenant: "acme",
        visitor_type: "t-visitor",
        host: "jeton-hote",
        answers: { last_name: "Curie" },
        locale: "fr",
        signature: null,
        policies: [],
        tasks: [],
        safety_viewed: false,
        photo: null,
        photo_consent: false,
      });
      store.reset();
      expect([store.values, store.host, store.result]).toEqual([{}, null, null]);
    });

    it("envoie les tâches cochées avec l'arrivée et les efface au retour à l'accueil (VIS-11)", () => {
      const store = useKioskStore();
      store.toggleTask("t0");
      store.toggleTask("t1");
      store.toggleTask("t1");
      expect(store.confirmedTasks).toEqual(["t0"]);
      store.home();
      expect([store.confirmedTasks, store.tasks]).toEqual([[], null]);
    });

    it("ramène sur l'écran du premier champ refusé par le serveur", async () => {
      vi.stubGlobal(
        "fetch",
        vi
          .fn()
          .mockImplementation(
            async () =>
              new Response(JSON.stringify({ fields: { last_name: "obligatoire" } }), { status: 422 }),
          ),
      );
      const store = onIdentity();
      await store.advance();
      await store.advance();
      expect(store.screen).toBe("identity");
      expect(store.errors).toEqual({ last_name: "obligatoire" });
      store.setValue("last_name", "Curie");
      expect(store.errors).toEqual({});
    });

    // Revue N6/N7 : refus « autre personne » (prénom et nom changés) : la tablette oublie la fiche montrée, vide les seuls
    // préremplis non touchés, garde ce qui a été tapé, le dit, et renvoie AVEC le jeton et new_person.
    it("refus « autre personne » : fiche oubliée, préremplis non touchés vidés, renvoi avec jeton et new_person", async () => {
      const fetchMock = vi
        .fn()
        .mockResolvedValueOnce(
          new Response(
            JSON.stringify({ error: "invalid", fields: { last_name: "obligatoire" }, other_person: true }),
            { status: 422 },
          ),
        )
        .mockResolvedValue(new Response(JSON.stringify({ ok: true }), { status: 201 }));
      vi.stubGlobal("fetch", fetchMock);
      const store = onIdentity();
      store.returningToken = "jeton-a";
      store.card = {
        fields: [
          { key: "first_name", label: "Prénom", value: "Camille" },
          { key: "last_name", label: "Nom", value: "Exempla" },
        ],
      } as never;
      store.values = { ...store.values, first_name: "Jean", last_name: "Exempla" };
      await store.advance();
      await store.advance();
      expect(store.screen).toBe("identity");
      expect([store.card, store.returningToken, store.completeInfo]).toEqual([null, "jeton-a", true]);
      expect(store.values.last_name).toBe("");
      expect(store.values.first_name).toBe("Jean");
      store.setValue("last_name", "Exempla");
      // Revue m2 : règlements et consignes reçoivent aussi new_person (la fiche montrée ne dispense plus de rien).
      fetchMock.mockResolvedValueOnce(new Response(JSON.stringify({ policies: [] }), { status: 200 }));
      await store.loadPolicies();
      const policiesBody = JSON.parse(fetchMock.mock.calls.at(-1)![1].body as string);
      expect([policiesBody.returning, policiesBody.new_person]).toEqual(["jeton-a", true]);
      fetchMock.mockResolvedValueOnce(new Response(JSON.stringify({ due: false }), { status: 200 }));
      await store.loadSafety();
      const safetyBody = JSON.parse(fetchMock.mock.calls.at(-1)![1].body as string);
      expect([safetyBody.returning, safetyBody.new_person]).toEqual(["jeton-a", true]);
      await store.advance();
      const body = JSON.parse(fetchMock.mock.calls.at(-1)![1].body as string);
      expect([body.returning, body.new_person]).toEqual(["jeton-a", true]);
      expect(body.answers.last_name).toBe("Exempla");
      store.home();
      expect(store.completeInfo).toBe(false);
    });

    it("autre personne : la saisie propre ignore les valeurs préremplies de la fiche laissées telles quelles", () => {
      const store = onIdentity();
      store.card = {
        fields: [
          { key: "salutation", label: "Civilité", value: "ms" },
          { key: "first_name", label: "Prénom", value: "Camille" },
          { key: "last_name", label: "Nom", value: "Exempla" },
        ],
      } as never;
      store.values = { ...store.values, salutation: "ms", first_name: "Dominique", last_name: "Martin" };
      expect(store.ownValues).toEqual({ first_name: "Dominique", last_name: "Martin" });
      store.values = { ...store.values, first_name: "Camille", last_name: "Exempla-Martin" };
      expect(store.ownValues.salutation).toBe("ms"); // un seul des deux changé : la même personne, tout est gardé
    });

    it("compare les noms comme le serveur : accents latins et casse ignorés, « й » distinct de « и »", () => {
      const store = onIdentity();
      store.card = {
        fields: [
          { key: "salutation", label: "Civilité", value: "ms" },
          { key: "first_name", label: "Prénom", value: "Hélène" },
          { key: "last_name", label: "Nom", value: "Exempla" },
        ],
      } as never;
      store.values = { ...store.values, salutation: "ms", first_name: "helene", last_name: "Martin" };
      expect(store.ownValues.salutation).toBe("ms"); // « helene » = « Hélène » : un seul nom changé
      store.card = {
        fields: [
          { key: "salutation", label: "Civilité", value: "ms" },
          { key: "first_name", label: "Prénom", value: "Андрей" },
          { key: "last_name", label: "Nom", value: "Exempla" },
        ],
      } as never;
      store.values = { ...store.values, first_name: "Андреи", last_name: "Martin" };
      expect(store.ownValues.salutation).toBeUndefined(); // й ≠ и : prénom ET nom changés, autre personne
    });

    it("refus ordinaire après une fiche montrée : fiche, jeton et saisie gardés", async () => {
      vi.stubGlobal(
        "fetch",
        vi.fn().mockResolvedValue(
          new Response(JSON.stringify({ error: "invalid", fields: { last_name: "obligatoire" } }), {
            status: 422,
          }),
        ),
      );
      const store = onIdentity();
      store.returningToken = "jeton-a";
      store.card = { fields: [{ key: "last_name", label: "Nom", value: "Exempla" }] } as never;
      store.values = { ...store.values, last_name: "Exempla" };
      await store.advance();
      await store.advance();
      expect([store.returningToken, store.values.last_name, store.completeInfo]).toEqual([
        "jeton-a",
        "Exempla",
        false,
      ]);
    });
  });
  // Reprise après un refus différé (KIO-11, KIO-12, KIO-05) : le serveur exige les consignes, placées AVANT la photo ;
  // la tablette ne montre que l'écran demandé, puis renvoie l'arrivée avec la photo déjà prise, sans repasser par elle.
  it("après un refus « consignes » (configuration changée), montre seulement cet écran puis renvoie l'arrivée avec la photo prise", async () => {
    const contractor: KioskVisitorType = {
      ...visitor,
      public_id: "t-contractor",
      key: "contractor",
      flow: ["identity", "host", "safety", "photo", "summary"],
    };
    const result = {
      check_in: { public_id: "c1" },
      host: { name: "David Favre", notified: true },
      waiting_area: null,
      instructions: null,
      departure_qr: "data:image/svg+xml;base64,",
      preview: false,
    };
    // Le contrôle « passage déjà ouvert » de l'identité (204) précède les arrivées (URG-01, 29/11).
    const arrivals = [
      new Response(JSON.stringify({ fields: { safety: "à lire" } }), { status: 422 }),
      new Response(JSON.stringify(result), { status: 201 }),
    ];
    const fetchMock = vi
      .fn()
      .mockImplementation(async (url: string) =>
        String(url).includes("presence_check") ? new Response(null, { status: 204 }) : arrivals.shift(),
      );
    vi.stubGlobal("fetch", fetchMock);
    const store = useKioskStore();
    store.registerScreens(["welcome", "type", "identity", "host", "safety", "photo", "summary"]);
    store.boot({
      ...shared,
      tenants: [{ ...shared.tenants[0], photo_enabled: true, visitor_types: [contractor] }],
    });
    store.chooseAction("unannounced");
    expect(store.flow).toEqual(["identity", "host", "safety", "photo", "summary"]); // consignes à leur place
    store.setValue("last_name", "Curie");
    await store.advance();
    store.chooseHost({ id: "jeton-hote", name: "David Favre" });
    await store.advance();
    expect(store.screen).toBe("safety");
    store.next(); // l'écran se passe lui-même quand rien n'est dû (Safety.vue) ; le serveur les exige ensuite
    expect(store.screen).toBe("photo");
    store.photoConsent = true;
    store.photo = "data:image/jpeg;base64,AAAA";
    await store.advance();
    expect(store.screen).toBe("safety"); // refus du serveur : seul l'écran demandé s'ouvre
    store.safetyViewed = true;
    await store.advance();
    expect(store.screen).toBe("summary"); // pas de retour sur la photo
    const posts = fetchMock.mock.calls.filter((call) => String(call[0]).includes("/kiosk/check_ins"));
    expect(posts).toHaveLength(2);
    expect(JSON.parse(posts[1][1].body)).toMatchObject({
      safety_viewed: true,
      photo: "data:image/jpeg;base64,AAAA",
      photo_consent: true,
    });
    vi.unstubAllGlobals();
  });

  it("ignore une réponse arrivée après le retour à l'accueil (époque, relecture PC2)", async () => {
    let release: (value: Response) => void = () => undefined;
    vi.stubGlobal(
      "fetch",
      vi.fn().mockImplementation(() => new Promise<Response>((resolve) => (release = resolve))),
    );
    const store = useKioskStore();
    store.registerScreens(["welcome", "type", "identity", "host", "summary"]);
    store.boot({ ...shared, tenants: [shared.tenants[0]] });
    store.chooseAction("unannounced");
    store.chooseType("t-visitor");
    const pending = store.submit();
    store.reset();
    release(
      new Response(JSON.stringify({ check_in: { public_id: "c" }, host: { name: "X", notified: true } }), {
        status: 201,
      }),
    );
    expect(await pending).toBe(false);
    expect([store.result, store.screen]).toEqual([null, "welcome"]);
    vi.unstubAllGlobals();
  });

  // V2-14 : une visite annoncée vers un type qui n'est pas à l'accueil (retiré, ou pas
  // encore publié) joue le type joint par le serveur ; il est oublié au retour à l'accueil.
  it("visite annoncée : joue le type joint s'il n'est pas à l'accueil, puis l'oublie", async () => {
    const store = useKioskStore();
    store.boot({ ...shared, tenants: [shared.tenants[0]] });
    store.chooseAction("announced");
    const retired: KioskVisitorType = {
      ...visitor,
      public_id: "t-retired",
      flow: ["identity", "host", "policy", "summary"],
    };
    await store.startAnnounced("tok", {
      host: { name: "X" },
      visitor_type: "t-retired",
      type: retired,
    });
    expect([store.visitorType?.public_id, store.flow, store.screen]).toEqual([
      "t-retired",
      ["policy", "summary"],
      "policy",
    ]);
    store.reset();
    expect([store.unlistedType, store.visitorTypes.map((t) => t.public_id)]).toEqual([
      null,
      ["t-visitor", "t-delivery"],
    ]);
  });
});
