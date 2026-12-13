// Exigences couvertes : KIO-01, KIO-07 (régression de 298a8df3 et relecture d'Axionyx du 28/11 08h19) : le message de la
// borne n'est jamais retiré pendant un appui ; retiré après le premier toucher, à 8 s hors appui, ou à la fin d'un appui
// relâché OU ANNULÉ (défilement) qui couvrait l'échéance.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { dismissKioskFlashes } from "./kiosk_flash";

describe("message de la borne : retrait sans perdre un toucher", () => {
  let flash: HTMLElement;
  beforeEach(() => {
    vi.useFakeTimers();
    document.body.innerHTML = `<p class="flash">Tablette activée.</p>`;
    flash = document.querySelector(".flash")!;
  });
  afterEach(() => vi.useRealTimers());
  const fire = (type: string) => window.dispatchEvent(new Event(type));

  it("reste pendant un appui, disparaît après l'action du toucher", () => {
    dismissKioskFlashes([flash]);
    fire("pointerdown");
    vi.advanceTimersByTime(100);
    expect(flash.isConnected).toBe(true);
    fire("pointerup");
    fire("click");
    vi.advanceTimersByTime(1);
    expect(flash.isConnected).toBe(false);
  });

  // La hauteur du message est retirée de celle de l'écran tant qu'il est là, puis rendue.
  it("pose sa hauteur dans --kiosk-flash-h, remise à 0 au retrait", () => {
    flash.getBoundingClientRect = () => ({ height: 53.4 }) as DOMRect;
    dismissKioskFlashes([flash]);
    const value = () => document.documentElement.style.getPropertyValue("--kiosk-flash-h");
    expect(value()).toBe("54px");
    vi.advanceTimersByTime(8000);
    expect(flash.isConnected).toBe(false);
    expect(value()).toBe("0px");
  });

  it("disparaît à 8 s sans appui", () => {
    dismissKioskFlashes([flash]);
    vi.advanceTimersByTime(7999);
    expect(flash.isConnected).toBe(true);
    vi.advanceTimersByTime(1);
    expect(flash.isConnected).toBe(false);
  });

  it("appui en cours à 8 s : retiré à la fin de l'appui, relâché ou ANNULÉ", () => {
    for (const end of ["pointerup", "pointercancel"]) {
      document.body.innerHTML = `<p class="flash">Tablette activée.</p>`;
      const el = document.querySelector(".flash")!;
      const win = new EventTarget() as unknown as Window;
      Object.assign(win, { setTimeout: window.setTimeout.bind(window) });
      dismissKioskFlashes([el], win);
      win.dispatchEvent(new Event("pointerdown"));
      vi.advanceTimersByTime(8000);
      expect(el.isConnected).toBe(true); // jamais pendant l'appui
      win.dispatchEvent(new Event(end));
      vi.advanceTimersByTime(1);
      expect(el.isConnected).toBe(false);
    }
  });
});
