import { afterEach, describe, expect, it, vi } from "vitest";
import {
  api,
  ApiError,
  errorMessage,
  NetworkError,
  replayable,
  retryAfterMinutes,
  setUnauthorizedHandler,
} from "./api";
import replayGetExclusions from "./replay_get_exclusions.json";

describe("api", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("envoie le JSON avec le jeton CSRF et laisse le navigateur typer un FormData", async () => {
    document.head.innerHTML = `<meta name="csrf-token" content="jeton">`;
    const fetchMock = vi
      .fn()
      .mockImplementation(async () => new Response(JSON.stringify({ ok: true }), { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    await api("/app/x", { method: "PATCH", body: JSON.stringify({ a: 1 }) });
    const json = fetchMock.mock.calls[0][1].headers as Headers;
    expect(json.get("Content-Type")).toBe("application/json");
    expect(json.get("X-CSRF-Token")).toBe("jeton");
    await api("/app/x", { method: "PATCH", body: new FormData() });
    expect((fetchMock.mock.calls[1][1].headers as Headers).get("Content-Type")).toBeNull();
  });

  it("traduit les erreurs : détails de validation, refus, message générique", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue(new Response(JSON.stringify({ details: ["Nom vide"] }), { status: 422 })),
    );
    const error = await api("/app/x").catch((e) => e);
    expect(error).toBeInstanceOf(ApiError);
    expect(errorMessage(error, "Erreur", "Interdit")).toBe("Nom vide");
    expect(errorMessage(new ApiError(403, null), "Erreur", "Interdit")).toBe("Interdit");
    expect(errorMessage(new Error("x"), "Erreur", "Interdit")).toBe("Erreur");
    // 404 : « introuvable » seulement si l'écran le demande (fiche) ; sinon le message générique.
    expect(errorMessage(new ApiError(404, null), "Erreur", "Interdit", "Introuvable")).toBe("Introuvable");
    expect(errorMessage(new ApiError(404, null), "Erreur", "Interdit")).toBe("Erreur");
    // Refus nommé par champ (vidéo de sécurité, démo 272f0f55) : le texte du serveur.
    const fields = { fields: { video: "Type de fichier non accepté." } };
    expect(errorMessage(new ApiError(422, fields), "Erreur", "Interdit")).toBe(
      "Type de fichier non accepté.",
    );
    expect(errorMessage(new ApiError(422, { fields: [] }), "Erreur", "Interdit")).toBe("Erreur");
  });

  // Lot RELIQUAT R1 : un 429 dit « trop de tentatives » avec le délai DU SERVEUR (corps retry_after, sinon en-tête
  // Retry-After), arrondi à la minute au-dessus ; sans délai donné, aucune durée ; sans message posé, le générique.
  it("traduit un 429 avec le délai donné par le serveur, jamais inventé", async () => {
    const throttled = (minutes: number | undefined) =>
      minutes === undefined ? "Attendez." : `Attendez ${minutes} min.`;
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue(
        new Response(JSON.stringify({ error: "too_many_requests" }), {
          status: 429,
          headers: { "Retry-After": "125" },
        }),
      ),
    );
    const fromHeader = (await api("/app/visits/v1", { method: "PATCH" }).catch((e) => e)) as ApiError;
    expect([fromHeader.retryAfter, retryAfterMinutes(fromHeader)]).toEqual([125, 3]);
    expect(errorMessage(fromHeader, "Erreur", "Interdit", undefined, undefined, throttled)).toBe(
      "Attendez 3 min.",
    );
    const body = new ApiError(429, { retry_after: 600 }, 3600);
    expect(errorMessage(body, "Erreur", "Interdit", undefined, undefined, throttled)).toBe(
      "Attendez 10 min.",
    );
    expect(errorMessage(new ApiError(429, null), "Erreur", "Interdit", undefined, undefined, throttled)).toBe(
      "Attendez.",
    );
    vi.stubGlobal(
      "fetch",
      vi
        .fn()
        .mockResolvedValue(
          new Response("", { status: 429, headers: { "Retry-After": "Wed, 09 Dec 2026 20:00:00 GMT" } }),
        ),
    );
    expect(retryAfterMinutes((await api("/app/x").catch((e) => e)) as ApiError)).toBeUndefined();
    expect(errorMessage(body, "Erreur", "Interdit", undefined, undefined, undefined)).toBe("Erreur");
  });

  // Une 401 (borne révoquée pendant le parcours) appelle le gestionnaire posé par le kiosque, qui
  // rouvre l'écran d'activation ; l'erreur est levée comme avant, une 403 n'appelle rien.
  it("appelle le gestionnaire de 401, jamais pour une 403", async () => {
    const handler = vi.fn();
    setUnauthorizedHandler(handler);
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue(new Response(JSON.stringify({ error: "forbidden" }), { status: 403 })),
    );
    expect(await api("/kiosk/hosts").catch((e) => e)).toBeInstanceOf(ApiError);
    expect(handler).not.toHaveBeenCalled();
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response("<html>", { status: 401 })));
    await api("/kiosk/hosts").catch(() => null);
    expect(handler).toHaveBeenCalledTimes(1);
    setUnauthorizedHandler(undefined);
  });
});

// Relecture d'Axionyx du 28/11 (démo, étape 35 du paramétrage) : le navigateur a perdu la réponse d'un PATCH que le
// serveur avait enregistré (200 côté Rails, 499 côté proxy) ; l'écran disait « Une erreur est survenue ». Une écriture
// idempotente (PATCH, PUT) est rejouée une fois ; une création ou une suppression ne l'est jamais et l'erreur le dit.
describe("api : réponse perdue en route", () => {
  afterEach(() => vi.unstubAllGlobals());
  const lost = () => vi.fn().mockRejectedValue(new TypeError("Failed to fetch"));

  it("rejoue une fois un PATCH de la liste blanche (fiche du site en JSON sans Wi-Fi, entité)", async () => {
    for (const path of ["/app/admin/sites/01a2", "/app/admin/tenant"]) {
      const fetchMock = vi
        .fn()
        .mockRejectedValueOnce(new TypeError("Failed to fetch"))
        .mockResolvedValueOnce(new Response(JSON.stringify({ ok: true }), { status: 200 }));
      vi.stubGlobal("fetch", fetchMock);
      await expect(api(path, { method: "PATCH", body: JSON.stringify({ settings: {} }) })).resolves.toEqual({
        ok: true,
      });
      expect(fetchMock).toHaveBeenCalledTimes(2);
    }
  });

  // Relecture d'Axionyx du 28/11 05h24 : rejeu par liste blanche de chemins prouvés idempotents, jamais par méthode.
  for (const [label, path, init] of [
    ["une visite (e-mail « Visite modifiée »)", "/app/visits/01a2", { method: "PATCH", body: "{}" }],
    ["la fin d'une évacuation", "/app/evacuations/01a2/end", { method: "PATCH", body: "{}" }],
    [
      "la fiche du site avec le Wi-Fi (journalisé à chaque envoi)",
      "/app/admin/sites/01a2",
      { method: "PATCH", body: JSON.stringify({ wifi: { ssid: "x" } }) },
    ],
    ["les plans du site (fichiers)", "/app/admin/sites/01a2", { method: "PATCH", body: new FormData() }],
    ["une création", "/app/visits", { method: "POST", body: "{}" }],
  ] as const) {
    it(`ne rejoue jamais ${label} ; le message dit que la réponse n'est pas arrivée`, async () => {
      const fetchMock = lost();
      vi.stubGlobal("fetch", fetchMock);
      const error = await api(path, init as RequestInit).catch((e: unknown) => e);
      expect(fetchMock).toHaveBeenCalledTimes(1);
      expect(errorMessage(error, "Une erreur est survenue.", "Interdit", undefined, "Réponse perdue")).toBe(
        "Réponse perdue",
      );
    });
  }
});

// Décision d'Axionyx du 28/11 (b) : démo, deux réponses servies par Rails en ~100 ms jamais arrivées (nginx 499), dont
// un GET /app/hosts?q=… (liste d'hôtes vide). Une lecture GET perdue est rejouée UNE fois, sauf les routes GET qui
// journalisent ou ont un effet de bord : liste replay_get_exclusions.json, prouvée par
// spec/requests/replay_get_exclusions_spec.rb (toutes les routes GET des quatre espaces).
describe("api : lecture GET dont la réponse s'est perdue", () => {
  afterEach(() => vi.unstubAllGlobals());

  for (const [label, path, init] of [
    ["la recherche d'hôtes (cas de la démo)", "/app/hosts?q=Gian", {}],
    ["une fiche de visite", "/app/visits/01a2", { method: "GET" }],
    ["l'état du kiosque", "/kiosk/state", {}],
  ] as const) {
    it(`rejoue une fois ${label} puis rend le résultat`, async () => {
      const fetchMock = vi
        .fn()
        .mockRejectedValueOnce(new TypeError("Failed to fetch"))
        .mockResolvedValueOnce(new Response(JSON.stringify({ hosts: ["Gian"] }), { status: 200 }));
      vi.stubGlobal("fetch", fetchMock);
      await expect(api(path, init as RequestInit)).resolves.toEqual({ hosts: ["Gian"] });
      expect(fetchMock).toHaveBeenCalledTimes(2);
      expect(fetchMock.mock.calls[1][0]).toBe(path);
    });
  }

  it("ne rejoue qu'une fois : deux pertes de suite donnent une NetworkError", async () => {
    const fetchMock = vi.fn().mockRejectedValue(new TypeError("Failed to fetch"));
    vi.stubGlobal("fetch", fetchMock);
    await expect(api("/app/hosts?q=Gian")).rejects.toBeInstanceOf(NetworkError);
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  for (const [label, path] of [
    ["la liste de surveillance (watchlist.viewed)", "/app/watchlist"],
    ["une entrée de la liste de surveillance", "/app/watchlist/01a2"],
    ["le registre (cross_tenant.read)", "/app/registry?site=01a2&date=2026-11-28"],
    ["les présents (cross_tenant.read)", "/app/presence?site=01a2"],
    ["la liste d'urgence, même en PDF hors ligne", "/app/emergency.pdf?offline=1"],
    ["l'appel nominal", "/app/evacuations/01a2/roll_call"],
    ["la page du lien visiteur", "/visit/jeton--signe"],
    ["la recherche d'une personne (subject.searched)", "/app/admin/data_subjects?q=Martin"],
  ] as const) {
    it(`ne rejoue jamais ${label} : NetworkError après un seul envoi`, async () => {
      const fetchMock = vi.fn().mockRejectedValue(new TypeError("Failed to fetch"));
      vi.stubGlobal("fetch", fetchMock);
      const error = await api(path).catch((e: unknown) => e);
      expect(error).toBeInstanceOf(NetworkError);
      expect(fetchMock).toHaveBeenCalledTimes(1);
      expect(replayable(path, {})).toBe(false);
    });
  }

  it("lit la liste d'exclusion partagée avec la spec Ruby et laisse les écritures à REPLAYABLE", () => {
    expect(replayGetExclusions.exclusions.length).toBeGreaterThan(0);
    for (const { pattern } of replayGetExclusions.exclusions) expect(() => new RegExp(pattern)).not.toThrow();
    expect(replayable("/app/hosts?q=x", {})).toBe(true);
    expect(replayable("/app/hosts", { method: "POST" })).toBe(false);
    expect(replayable("/app/admin/tenant", { method: "PATCH" })).toBe(true);
    expect(replayable("/app/visits/01a2", { method: "PATCH", body: "{}" })).toBe(false);
  });
});
