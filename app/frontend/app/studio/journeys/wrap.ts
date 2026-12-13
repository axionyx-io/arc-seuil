// Découpe d'un libellé du dessin du parcours (JourneyLine) en lignes d'au plus « room » de large, mesurées par « width ».
// Coupe aux espaces ; un mot seul plus large que la place (mot composé allemand, « Fahrzeugzulassungsbescheinigungs… »)
// est coupé au caractère en dernier recours, un trait d'union en fin de morceau : jamais rogné au bord du dessin. Aucun
// morceau de moins de MIN_PIECE lettres (« …nschi-ld », réel de la revue de code sous WebKit, 12/12) : la fin prend des lettres au
// morceau précédent, plus court, donc toujours dans la place.
export const MIN_PIECE = 3;

export function wrapText(text: string, room: number, width: (part: string) => number): string[] {
  const out: string[] = [];
  let line = "";
  for (const word of text.split(" ")) {
    const next = line ? `${line} ${word}` : word;
    if (width(next) <= room) {
      line = next;
      continue;
    }
    if (line) out.push(line);
    let rest = word;
    while (rest.length > 1 && width(rest) > room) {
      let n = rest.length - 1;
      while (n > 1 && width(`${rest.slice(0, n)}-`) > room) n--;
      if (rest.length - n < MIN_PIECE && rest.length - MIN_PIECE >= MIN_PIECE) n = rest.length - MIN_PIECE;
      out.push(`${rest.slice(0, n)}-`);
      rest = rest.slice(n);
    }
    line = rest;
  }
  if (line) out.push(line);
  return out;
}
