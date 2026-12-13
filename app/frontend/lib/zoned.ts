// Date (AAAA-MM-JJ) et heure (HH:MM) murales d'un instant ISO dans un fuseau donné (INT-11 : invitation Outlook reçue
// en UTC, saisie dans le fuseau du site choisi).
export function wallClockInZone(iso: string, timeZone: string): { date: string; time: string } {
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat("en-GB", {
      timeZone,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
      hour: "2-digit",
      minute: "2-digit",
      hourCycle: "h23",
    })
      .formatToParts(new Date(iso))
      .map((p) => [p.type, p.value]),
  );
  return { date: `${parts.year}-${parts.month}-${parts.day}`, time: `${parts.hour}:${parts.minute}` };
}
