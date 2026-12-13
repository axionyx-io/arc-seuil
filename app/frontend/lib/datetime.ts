import { sessionStoreIfAny } from "@/app/stores/session";
// Langue des formats de date : anglais britannique (jour avant mois, 24 h) plutôt que le format américain que
// donne « en » (audit neutre du 26/11) ; les autres langues telles quelles.
export function intlLocale(locale: string): string {
  return locale === "en" ? "en-GB" : locale;
}
// Date et heure d'une visite dans le fuseau de son SITE, jamais celui du navigateur (PC3) : une visite saisie à
// 10:00 à Zurich s'affiche 10:00 partout, comme dans l'e-mail et l'invitation de calendrier.
export function formatInZone(
  iso: string,
  locale: string,
  timeZone: string,
  month: "short" | "long" = "short",
): string {
  return new Intl.DateTimeFormat(intlLocale(locale), {
    year: "numeric",
    month,
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
    timeZone,
  }).format(new Date(iso));
}
// Heure seule (HH:MM) dans le fuseau du site : registre, présents, liste d'urgence (lot 2).
export function formatTimeInZone(iso: string, locale: string, timeZone: string): string {
  return new Intl.DateTimeFormat(intlLocale(locale), { hour: "2-digit", minute: "2-digit", timeZone }).format(
    new Date(iso),
  );
}

// Fuseau des heures du back-office qui n'ont pas de site propre (Envois, Journal, alertes…) : celui de l'entité, posé par
// le contexte de session ; Europe/Zurich hors session (tests, pages sans contexte). Jamais le fuseau du navigateur.
export function appTimeZone(): string {
  return sessionStoreIfAny()?.timeZone ?? "Europe/Zurich";
}
// Date « murale » sans fuseau (jour « AAAA-MM-JJ » d'une statistique, date et heure saisies dans un formulaire) : écrite
// telle quelle dans la langue de l'interface, sans conversion.
export function formatWallDate(
  ymd: string,
  locale: string,
  options: Intl.DateTimeFormatOptions,
  time = "12:00",
): string {
  const [y, m, d] = ymd.split("-").map(Number);
  const [hh, mm] = time.split(":").map(Number);
  return new Intl.DateTimeFormat(intlLocale(locale), { ...options, timeZone: "UTC" }).format(
    new Date(Date.UTC(y, m - 1, d, hh, mm)),
  );
}
// Date et heure (ou date seule) dans le fuseau de l'entité.
export function formatInAppZone(iso: string, locale: string, options: Intl.DateTimeFormatOptions): string {
  return new Intl.DateTimeFormat(intlLocale(locale), { ...options, timeZone: appTimeZone() }).format(
    new Date(iso),
  );
}
