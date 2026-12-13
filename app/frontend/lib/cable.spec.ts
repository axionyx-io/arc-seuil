import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { Consumer, SubscriptionCallbacks } from "@rails/actioncable";
import { FALLBACK_MS, live } from "@/lib/cable";

describe("live (REC-02)", () => {
  let callbacks: SubscriptionCallbacks = {};
  const unsubscribe = vi.fn();
  const consumer = {
    subscriptions: {
      create: (_channel: Record<string, string>, cb: SubscriptionCallbacks) => {
        callbacks = cb;
        return { unsubscribe };
      },
    },
    disconnect: vi.fn(),
  } as unknown as Consumer;
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it("interroge toutes les 5 s tant que le WebSocket n'est pas là, puis suit les signaux", () => {
    const refresh = vi.fn();
    const status = vi.fn();
    const handle = live({ channel: "PresenceChannel", site: "s" }, refresh, {
      connect: () => consumer,
      onStatus: status,
    });
    vi.advanceTimersByTime(FALLBACK_MS);
    expect(refresh).toHaveBeenCalledTimes(1);
    callbacks.connected?.();
    expect(refresh).toHaveBeenCalledTimes(2);
    expect(status.mock.calls).toEqual([[false], [true]]);
    vi.advanceTimersByTime(FALLBACK_MS * 3);
    expect(refresh).toHaveBeenCalledTimes(2);
    callbacks.received?.({ type: "changed" });
    callbacks.received?.({ type: "autre" });
    expect(refresh).toHaveBeenCalledTimes(3);
    handle.stop();
    expect(unsubscribe).toHaveBeenCalled();
  });

  it("repasse en interrogation quand le serveur retire les droits (revoked)", () => {
    const refresh = vi.fn();
    const status = vi.fn();
    live({ channel: "PresenceChannel", site: "s" }, refresh, { connect: () => consumer, onStatus: status });
    callbacks.connected?.();
    refresh.mockClear();
    callbacks.received?.({ type: "revoked" });
    expect(refresh).toHaveBeenCalledTimes(1);
    expect(status).toHaveBeenLastCalledWith(false);
    vi.advanceTimersByTime(FALLBACK_MS);
    expect(refresh).toHaveBeenCalledTimes(2);
  });

  it("reprend l'interrogation si le canal tombe ou est refusé", () => {
    const refresh = vi.fn();
    live({ channel: "PresenceChannel", site: "s" }, refresh, { connect: () => consumer });
    callbacks.connected?.();
    refresh.mockClear();
    callbacks.disconnected?.();
    vi.advanceTimersByTime(FALLBACK_MS * 2);
    expect(refresh).toHaveBeenCalledTimes(2);
  });
});
