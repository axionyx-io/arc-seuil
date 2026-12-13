import { describe, expect, it } from "vitest";
import { ApiError } from "@/lib/api";
import { REPEAT_MS, repeatFilter } from "@/kiosk/lib/qr_repeat";
import { isRateLimited, retryDelayMs, scanFailure } from "@/kiosk/lib/scan_errors";

// Exigences couvertes : KIO-03, KIO-07, OPT-02.
describe("relectures d'un même QR", () => {
  it("ne transmet qu'une fois un code tenu devant la caméra, à nouveau 3 s après l'avoir perdu de vue", () => {
    let now = 0;
    const fresh = repeatFilter(() => now);
    expect(fresh("A")).toBe(true);
    for (let i = 0; i < 100; i++) {
      now += 100; // 10 s de lectures continues
      expect(fresh("A")).toBe(false);
    }
    now += REPEAT_MS - 1;
    expect(fresh("A")).toBe(false);
    now += REPEAT_MS;
    expect(fresh("A")).toBe(true);
  });

  it("transmet aussitôt un code différent, puis l'ancien s'il revient", () => {
    let now = 0;
    const fresh = repeatFilter(() => now);
    expect(fresh("A")).toBe(true);
    now += 10;
    expect(fresh("B")).toBe(true);
    now += 10;
    expect(fresh("A")).toBe(true);
  });
});

describe("refus d'une lecture à la borne", () => {
  const t = (key: string) => key;
  it("dit « Patientez quelques secondes » pour un 429, jamais « Adressez-vous à l'accueil »", () => {
    expect(isRateLimited(new ApiError(429, null))).toBe(true);
    expect(scanFailure(new ApiError(429, null), t, "kiosk.qr_unknown")).toBe("kiosk.wait_seconds");
    expect(scanFailure(new ApiError(404, null), t, "kiosk.qr_unknown")).toBe("kiosk.qr_unknown");
    expect(scanFailure(new ApiError(500, null), t, "kiosk.qr_unknown")).toBe("kiosk.degraded");
    expect(scanFailure(new TypeError("réseau"), t, "kiosk.qr_unknown")).toBe("kiosk.degraded");
  });
});

describe("relance après un 429", () => {
  it("attend le délai restant donné par le serveur, entre 1 s et 55 s (avant la remise à l'accueil)", () => {
    expect(retryDelayMs(new ApiError(429, { retry_after: 12 }))).toBe(12_300);
    expect(retryDelayMs(new ApiError(429, { retry_after: 600 }))).toBe(55_300);
    expect(retryDelayMs(new ApiError(429, { retry_after: 0 }))).toBe(5_300);
    expect(retryDelayMs(new ApiError(429, null))).toBe(5_300);
  });
});
