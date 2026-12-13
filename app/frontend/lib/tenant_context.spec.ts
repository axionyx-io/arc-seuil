import { describe, expect, it, vi } from "vitest";
import type { Consumer, SubscriptionCallbacks } from "@rails/actioncable";
import { watchTenant, type TenantRef } from "@/lib/tenant_context";

// ADM-01 ; : nom de l'entité relu au signal et au retour sur l'onglet.
function setup(server: TenantRef) {
  let callbacks: SubscriptionCallbacks = {};
  const channels: unknown[] = [];
  const unsubscribe = vi.fn();
  const consumer = {
    subscriptions: {
      create: (channel: unknown, cb: SubscriptionCallbacks) => {
        channels.push(channel);
        callbacks = cb;
        return { unsubscribe };
      },
    },
  } as unknown as Consumer;
  let tenant: TenantRef = { name: "Acme SA", public_id: "t1" };
  const reload = vi.fn();
  const fetchContext = vi.fn(async () => ({ tenant: server }));
  const stop = watchTenant(
    () => tenant,
    (next) => (tenant = { ...tenant, name: next.name }),
    { connect: () => consumer, fetchContext, reload },
  );
  return {
    channels,
    unsubscribe,
    reload,
    fetchContext,
    stop,
    get tenant() {
      return tenant;
    },
    signal: (d: unknown) => callbacks.received?.(d),
  };
}
const flush = () => new Promise((r) => setTimeout(r, 0));

describe("watchTenant (ADM-01)", () => {
  it("s'abonne au canal de l'entité de la session et relit le nom au signal « changed »", async () => {
    const w = setup({ name: "Acme Renommée SA", public_id: "t1" });
    expect(w.channels).toEqual([{ channel: "TenantChannel", tenant: "t1" }]);
    w.signal({ type: "autre" });
    await flush();
    expect(w.fetchContext).not.toHaveBeenCalled();
    w.signal({ type: "changed" });
    await flush();
    expect(w.tenant.name).toBe("Acme Renommée SA");
    expect(w.reload).not.toHaveBeenCalled();
    w.stop();
    expect(w.unsubscribe).toHaveBeenCalled();
  });

  it("relit au retour sur l'onglet, pas quand il passe en arrière-plan, et plus après stop()", async () => {
    const w = setup({ name: "Acme Hors Écran SA", public_id: "t1" });
    const visibility = vi.spyOn(document, "visibilityState", "get");
    visibility.mockReturnValue("hidden");
    document.dispatchEvent(new Event("visibilitychange"));
    await flush();
    expect(w.fetchContext).not.toHaveBeenCalled();
    visibility.mockReturnValue("visible");
    document.dispatchEvent(new Event("visibilitychange"));
    await flush();
    expect(w.tenant.name).toBe("Acme Hors Écran SA");
    w.stop();
    document.dispatchEvent(new Event("visibilitychange"));
    await flush();
    expect(w.fetchContext).toHaveBeenCalledTimes(1);
    visibility.mockRestore();
  });

  it("recharge la page si la session a changé d'entité dans un autre onglet", async () => {
    const w = setup({ name: "Globex SA", public_id: "t2" });
    w.signal({ type: "changed" });
    await flush();
    expect(w.reload).toHaveBeenCalledTimes(1);
    expect(w.tenant.name).toBe("Acme SA");
    w.stop();
  });

  it("garde l'ancien nom si la relecture échoue", async () => {
    const w = setup({ name: "x", public_id: "t1" });
    w.fetchContext.mockRejectedValueOnce(new Error("réseau"));
    w.signal({ type: "changed" });
    await flush();
    expect(w.tenant.name).toBe("Acme SA");
    w.stop();
  });
});
