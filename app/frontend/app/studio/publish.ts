// Règles du dialogue Publier (V2-18, verdict maquette M4-M5) : la validation ne regarde QUE le mode choisi ; minutes de
// 1 à 1440 ; date et heure du SITE (AAAA-MM-JJ, HH:MM 24 h), à venir à l'heure du serveur, jamais l'horloge du poste.
import { wallClockInZone } from "@/lib/zoned";
import type { PublishWhen } from "@/app/studio/types";

export type Mode = "suggested" | "now" | "in10" | "in" | "at";
export interface DialogValues {
  mode: Mode;
  minutes: string;
  date: string;
  time: string;
}
export type Problem = "minutes" | "time" | null;

export const MINUTES_MIN = 1;
export const MINUTES_MAX = 1440;

// Instant ISO d'une date et heure murales dans un fuseau (sans bibliothèque) : on corrige l'écart du fuseau à cet instant.
export function zonedToIso(date: string, time: string, timeZone: string): string | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) return null;
  const [y, m, d] = date.split("-").map(Number);
  const [hh, mm] = time.split(":").map(Number);
  const guess = Date.UTC(y, m - 1, d, hh, mm);
  const wall = wallClockInZone(new Date(guess).toISOString(), timeZone);
  const [wy, wm, wd] = wall.date.split("-").map(Number);
  const [wh, wmin] = wall.time.split(":").map(Number);
  const offset = Date.UTC(wy, wm - 1, wd, wh, wmin) - guess;
  const iso = new Date(guess - offset).toISOString();
  // Heure inexistante (passage à l'heure d'été) : l'aller-retour ne retombe pas sur la saisie.
  const back = wallClockInZone(iso, timeZone);
  return back.date === date && back.time === time ? iso : null;
}

export function problemOf(values: DialogValues, serverNow: number, timeZone: string): Problem {
  if (values.mode === "in") {
    const n = Number(values.minutes);
    return Number.isInteger(n) && n >= MINUTES_MIN && n <= MINUTES_MAX ? null : "minutes";
  }
  if (values.mode === "at") {
    const iso = zonedToIso(values.date, values.time, timeZone);
    return iso && Date.parse(iso) > serverNow ? null : "time";
  }
  return null;
}

export function requestOf(values: DialogValues, suggestedAt: string, timeZone: string): PublishWhen {
  switch (values.mode) {
    case "now":
      return { when: "now" };
    case "in10":
      return { when: "in", minutes: 10 };
    case "in":
      return { when: "in", minutes: Number(values.minutes) };
    case "at":
      return { when: "at", date: values.date, time: values.time };
    case "suggested": {
      const wall = wallClockInZone(suggestedAt, timeZone);
      return { when: "at", date: wall.date, time: wall.time };
    }
  }
}
