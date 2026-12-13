import { wallClockInZone } from "@/lib/zoned";
import { formatWallDate } from "@/lib/datetime";
// Jour passé d'une visite (relecture2 08/12 15h16 ; Axionyx 09/12 08:42Z) : le JOUR choisi est comparé à celui du site
// d'après l'heure du SERVEUR (server_time à la lecture, plus le temps écoulé depuis), jamais d'après l'horloge du poste.
// Une heure déjà passée aujourd'hui n'est pas « passée » ici (limite volontaire : visiteur déjà arrivé ou en retard).
export interface ServerClock {
  at: number;
  receivedAt: number;
}
export function serverClock(serverTime: string | undefined): ServerClock | null {
  return serverTime ? { at: Date.parse(serverTime), receivedAt: Date.now() } : null;
}
export function isPastDay(ymd: string, timeZone: string, clock: ServerClock | null): boolean {
  if (!clock || !ymd) return false;
  const now = clock.at + (Date.now() - clock.receivedAt);
  return ymd < wallClockInZone(new Date(now).toISOString(), timeZone).date;
}
// Le serveur refusera-t-il ce déplacement (tp-m1) ? Heure murale choisie antérieure à « maintenant − tolérance » du
// SERVEUR, comparée en heure murale du site (chaînes AAAA-MM-JJ HH:MM).
export function refusedAsPast(
  ymd: string,
  hhmm: string,
  timeZone: string,
  clock: ServerClock | null,
  toleranceMin: number,
): boolean {
  if (!clock || !ymd || !hhmm) return false;
  const limit = clock.at + (Date.now() - clock.receivedAt) - toleranceMin * 60_000;
  const wall = wallClockInZone(new Date(limit).toISOString(), timeZone);
  return `${ymd} ${hhmm}` < `${wall.date} ${wall.time}`;
}
// « lundi 5 janvier 2026 » : date murale, sans conversion de fuseau.
export function pastDayLabel(ymd: string, locale: string): string {
  return formatWallDate(ymd, locale, { weekday: "long", day: "numeric", month: "long", year: "numeric" });
}
