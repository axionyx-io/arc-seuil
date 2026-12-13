import { beforeEach, describe, expect, it } from "vitest";
import { createPinia, setActivePinia } from "pinia";
import { useSessionStore } from "./session";

describe("session store", () => {
  beforeEach(() => setActivePinia(createPinia()));

  it("expose l'utilisateur, l'entité et répond aux permissions fines", () => {
    const store = useSessionStore();
    store.boot({
      user: { name: "Beat Keller", login: "b.keller" },
      tenant: { name: "Acme SA", public_id: "x" },
      permissions: ["settings.manage"],
      locale: "fr",
    });
    expect(store.user?.login).toBe("b.keller");
    expect(store.can("settings.manage")).toBe(true);
    expect(store.can("watchlist.manage")).toBe(false);
  });
});
