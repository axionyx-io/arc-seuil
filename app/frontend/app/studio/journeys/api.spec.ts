// Exigences couvertes : V2-14 — forme exacte de l'API du Parcours (App::Admin::JourneysController) : liste, brouillon
// (200 / 422 sans écriture), validation, versions, reprise par public_id ; libellés dans la langue du back-office.
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  getVersion,
  listJourneys,
  listVersions,
  restoreVersion,
  saveDraft,
  typeView,
  validateJourney,
} from "./api";
import { legacyJourney } from "@/lib/journey";

const doc = legacyJourney(["identity", "host", "summary"], []);
function reply(status: number, body: unknown) {
  return vi
    .fn()
    .mockResolvedValue(
      new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } }),
    );
}
afterEach(() => vi.unstubAllGlobals());

describe("API du Parcours", () => {
  it("liste : forme du serveur, site en paramètre, vue locale des libellés", async () => {
    const row = {
      public_id: "t1",
      key: "contractor",
      name_i18n: { fr: "Intervenant", de: "Handwerker" },
      fields: [
        {
          key: "zone",
          kind: "list",
          label_i18n: { fr: "Zone ?" },
          options: [{ value: "a", label_i18n: { fr: "Atelier", en: "Workshop" } }],
        },
      ],
      draft: { document: doc, sha256: null, updated_at: null },
      latest_version: null,
      published_version: { id: "v1", number: 3, sha256: "s", frozen_at: "2026-12-02T10:00:00Z" },
    };
    const fetch = reply(200, { steps: ["identity"], facts: ["returning"], visitor_types: [row] });
    vi.stubGlobal("fetch", fetch);
    const index = await listJourneys("site 1");
    expect(String(fetch.mock.calls[0][0])).toContain("/app/admin/journeys?site=site%201");
    expect(index.visitor_types[0].published_version?.number).toBe(3);
    const view = typeView(index.visitor_types[0], "en");
    expect(view.name).toBe("Intervenant");
    expect(view.fields[0]).toEqual({
      key: "zone",
      kind: "list",
      label: "Zone ?",
      options: [{ value: "a", label: "Workshop" }],
    });
    expect(typeView(index.visitor_types[0], "de").name).toBe("Handwerker");
  });

  it("brouillon : 200 → draft ; 422 → erreurs, rien d'autre", async () => {
    vi.stubGlobal("fetch", reply(200, { draft: { document: doc, sha256: "x", updated_at: "t" } }));
    expect(await saveDraft("t1", doc)).toEqual({
      ok: true,
      draft: { document: doc, sha256: "x", updated_at: "t" },
    });
    const errors = [{ key: "journey.errors.required_step", details: { step: "host" } }];
    const fetch = reply(422, { errors });
    vi.stubGlobal("fetch", fetch);
    expect(await saveDraft("t1", doc)).toEqual({ ok: false, errors });
    expect(fetch.mock.calls[0][0]).toBe("/app/admin/journeys/t1/draft");
    expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ document: doc, base_sha256: null });
  });

  it("validation, versions, reprise par public_id de version", async () => {
    vi.stubGlobal("fetch", reply(200, { errors: [] }));
    expect(await validateJourney("t1", doc)).toEqual([]);
    const versions = [{ id: "v2", number: 2, sha256: "b", frozen_at: null }];
    vi.stubGlobal("fetch", reply(200, { versions }));
    expect(await listVersions("t1")).toEqual(versions);
    const fetch = reply(200, { draft: { document: doc, sha256: "b", updated_at: "t" } });
    vi.stubGlobal("fetch", fetch);
    expect(await restoreVersion("t1", "v2", "a")).toEqual({
      ok: true,
      draft: { document: doc, sha256: "b", updated_at: "t" },
    });
    expect(fetch.mock.calls[0][0]).toBe("/app/admin/journeys/t1/restore");
    expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ version: "v2", base_sha256: "a" });
  });

  it("une version figée avec son document (GET …/versions/<id>)", async () => {
    const version = { id: "v 9", number: 9, sha256: "s", frozen_at: null, document: doc };
    const fetch = reply(200, { version });
    vi.stubGlobal("fetch", fetch);
    expect(await getVersion("t1", "v 9")).toEqual(version);
    expect(fetch.mock.calls[0][0]).toBe("/app/admin/journeys/t1/versions/v%209");
  });

  it("concurrence : le jeton lu part avec l'enregistrement et la reprise ; 409 stale → qui et quand", async () => {
    let fetch = reply(200, { draft: { document: doc, sha256: "y", updated_at: "t" } });
    vi.stubGlobal("fetch", fetch);
    await saveDraft("t1", doc, "x");
    expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ document: doc, base_sha256: "x" });
    const stale = { error: "stale", modified_by: "Admin Acme", modified_at: "2026-12-02T21:05:00Z" };
    vi.stubGlobal("fetch", reply(409, stale));
    expect(await saveDraft("t1", doc, "x")).toEqual({
      ok: false,
      stale: { modified_by: "Admin Acme", modified_at: "2026-12-02T21:05:00Z" },
    });
    fetch = reply(409, stale);
    vi.stubGlobal("fetch", fetch);
    expect(await restoreVersion("t1", "v2", "x")).toEqual({
      ok: false,
      stale: { modified_by: "Admin Acme", modified_at: "2026-12-02T21:05:00Z" },
    });
    expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ version: "v2", base_sha256: "x" });
    vi.stubGlobal("fetch", reply(422, { errors: [{ key: "journey.errors.cycle", details: {} }] }));
    expect(await restoreVersion("t1", "v2", "x")).toEqual({
      ok: false,
      errors: [{ key: "journey.errors.cycle", details: {} }],
    });
  });
});
