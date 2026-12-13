// Série d'une visite récurrente (VIS-06), calculée comme VisitRecurrence.schedule côté serveur : à partir de la date de
// la première visite, pas de `interval` jours, semaines ou mois jusqu'à la date de fin incluse ; « jours ouvrés
// seulement » (quotidienne) saute le samedi et le dimanche sans décaler la série ; un mois plus court ramène le jour au
// dernier du mois (Rails, `+ n.months`) ; 400 visites au plus. Les dates sont des dates murales du site (AAAA-MM-JJ) :
// aucun fuseau n'intervient dans le compte.
export interface RecurrenceRule {
  freq: string;
  interval: number;
  until: string;
  weekdays_only: boolean;
}

const MAX_OCCURRENCES = 400;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

function parse(date: string): Date | null {
  if (!ISO_DATE.test(date)) return null;
  const value = new Date(`${date}T00:00:00Z`);
  return Number.isNaN(value.getTime()) ? null : value;
}
function iso(date: Date): string {
  return date.toISOString().slice(0, 10);
}
function advance(first: Date, freq: string, n: number): Date {
  if (freq === "daily") return new Date(first.getTime() + n * 86_400_000);
  if (freq === "weekly") return new Date(first.getTime() + n * 7 * 86_400_000);
  const month = first.getUTCMonth() + n;
  const year = first.getUTCFullYear() + Math.floor(month / 12);
  const m = ((month % 12) + 12) % 12;
  const last = new Date(Date.UTC(year, m + 1, 0)).getUTCDate();
  return new Date(Date.UTC(year, m, Math.min(first.getUTCDate(), last)));
}
function weekend(date: Date): boolean {
  return date.getUTCDay() === 0 || date.getUTCDay() === 6;
}

export function seriesDates(start: string, rule: RecurrenceRule): string[] {
  const first = parse(start);
  const until = parse(rule.until);
  const interval = Math.trunc(Number(rule.interval));
  if (!first || !until || until < first || !["daily", "weekly", "monthly"].includes(rule.freq)) return [];
  if (!(interval >= 1 && interval <= 12)) return [];
  const skipWeekend = rule.weekdays_only && rule.freq === "daily";
  const dates: string[] = [];
  for (let step = 0; dates.length < MAX_OCCURRENCES; step += 1) {
    const date = advance(first, rule.freq, step * interval);
    if (date > until) break;
    if (!(skipWeekend && weekend(date))) dates.push(iso(date));
  }
  return dates;
}

type Translate = (key: string, named?: Record<string, unknown>) => string;

// Phrase dite avant l'enregistrement (refonte visuelle du 27/11, point 16) : quels jours, de quand à quand, combien
// de visites. Null tant que la fréquence ou la date de fin manque.
export function recurrenceSummary(
  start: string,
  rule: RecurrenceRule,
  t: Translate,
  locale: string,
): string | null {
  const first = parse(start);
  if (!rule.freq || !first || !parse(rule.until)) return null;
  const lang = locale === "en" ? "en-GB" : locale;
  const longDate = (d: string) =>
    new Intl.DateTimeFormat(lang, { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" }).format(
      parse(d)!,
    );
  const interval = Math.max(1, Math.trunc(Number(rule.interval)) || 1);
  const many = interval > 1 ? "_n" : "";
  const named = {
    n: interval,
    weekday: new Intl.DateTimeFormat(lang, { weekday: "long", timeZone: "UTC" }).format(first),
    day: first.getUTCDate(),
  };
  if (rule.freq === "daily" && rule.weekdays_only && weekend(first))
    return t("app.visits.recurrence_summary.weekend_start");
  const kind = rule.freq === "daily" ? (rule.weekdays_only ? "daily_weekdays" : "daily_all") : rule.freq;
  const dates = seriesDates(start, rule);
  if (!dates.length) return t("app.visits.recurrence_summary.empty");
  return t("app.visits.recurrence_summary.sentence", {
    rule: t(`app.visits.recurrence_summary.${kind}${many}`, named),
    from: longDate(dates[0]),
    until: longDate(rule.until),
    count: dates.length,
  });
}
