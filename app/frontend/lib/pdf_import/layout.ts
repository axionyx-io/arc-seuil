// Import PDF (V2 point 16, plan §3.6, étapes 1 à 5) : reconstruction de la structure à partir du modèle intermédiaire.
// - glyphes → lignes → fragments (un fragment = un morceau de ligne d'une seule colonne ou cellule) ;
// - en-têtes et pieds répétés (même texte, chiffres compris, au même endroit sur la majorité des pages) retirés ;
// - tableaux tracés (grille des traits fins) puis tableaux sans traits (colonnes alignées, signalés « à vérifier ») ;
// - ordre de lecture par découpe XY récursive (colonnes), titres par rang de taille, listes par puce ou numéro et
//   retrait, alignement d'après les marges de la colonne, mots coupés recollés, gras, italique et couleur.
// Sortie : HTML intermédiaire (styles en ligne), que cleanPaste ramène ensuite au schéma fermé de l'éditeur.
import richTextSchema from "@/lib/rich_text_schema.json";
import {
  IMAGE_MARK,
  union,
  type Box,
  type ImportReport,
  type PdfImage,
  type PdfModel,
  type PdfPage,
  type Reconstruction,
  type Run,
  type Zone,
} from "./model";

interface Fragment extends Box {
  page: number;
  runs: Run[];
  size: number;
  text: string;
  bullet?: { x: number; filled: boolean }; // puce dessinée à sa gauche
  breakBefore?: boolean; // retour à la ligne voulu avant cette ligne, dans le même paragraphe (adresses, horaires)
}

// Retour à la ligne dans un paragraphe : marqueur privé posé par joinLines, rendu en <br> à la sortie.
const LINE_BREAK = "\uE0B0";

interface TableElement extends Box {
  kind: "table";
  page: number;
  rows: Fragment[][][]; // ligne → cellule → fragments
  header: boolean;
  ruled: boolean;
}

interface ImageElement extends Box {
  kind: "image";
  page: number;
  image: PdfImage;
}

type Element = (Fragment & { kind: "text" }) | TableElement | ImageElement;
type Placed = Element & { frame: Box };

const right = (b: Box) => b.x + b.w;
const bottom = (b: Box) => b.y + b.h;
const baseline = (r: Box & { size?: number }) => r.y + (r.size ?? r.h) * 0.8;

// ---------- 1. lignes et fragments ----------

const MARKER_ONLY = /^\s*([•◦▪▫‣⁃●○■□∙·\-–—*]|\d{1,3}[.)]|[a-zA-Z][.)]|[ivxIVX]{1,4}[.)])\s*$/u;

// Blanc entre deux morceaux placés sans caractère espace (Word) : l'écart dépasse la moitié de la largeur réelle d'une
// espace dans la police (la plus étroite des deux ; corps × 0,25 si la police n'en dessine pas). Un mot collé légitime
// (« l'arbre », « 12,50 ») n'a pas d'écart, une espace en a une entière.
// Luminance relative d'une couleur « #rrggbb » (null : inconnue).
function luminance(color: string | null | undefined): number | null {
  const m = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(color ?? "");
  if (!m) return null;
  const [r, g, b] = [m[1], m[2], m[3]].map((h) => {
    const c = parseInt(h!, 16) / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!;
}

const spaceWidth = (prev: Run, r: Run) =>
  Math.min((prev.spaceEm ?? 0.25) * prev.size, (r.spaceEm ?? 0.25) * r.size);
export function spaceBetween(prev: Run, r: Run): boolean {
  return r.x - right(prev) > 0.5 * spaceWidth(prev, r);
}

function textOf(runs: Run[]): string {
  let out = "";
  runs.forEach((r, i) => {
    const prev = runs[i - 1];
    if (prev && !/\s$/.test(out) && !/^\s/.test(r.text) && spaceBetween(prev, r)) out += " ";
    out += r.text;
  });
  return out.replace(/\s+/g, " ").trim();
}

function makeFragment(page: number, runs: Run[]): Fragment {
  const box = union(runs);
  const weights = runs.map((r) => r.text.trim().length || 1);
  const size = runs.reduce((s, r, i) => s + r.size * weights[i]!, 0) / weights.reduce((a, b) => a + b, 0);
  return { ...box, page, runs, size, text: textOf(runs) };
}

// Lettrine (relecture2 lettrine.pdf, revue de code f.pdf, c.pdf) : une lettre seule, au moins deux fois plus grande que le texte,
// collée devant une ligne qui commence par une minuscule, est recollée au mot. Exposants (revue de code c.pdf « allergènes¹ ») :
// petit morceau haut placé, recollé au mot qu'il suit ; sinon laissé en place. Les deux décisions sont SIGNALÉES.
type ZoneKind = ImportReport["zones"][number]["kind"];
type ReportZone = ImportReport["zones"][number];

// zw-m2 : zones « mise en page déduite » de lignes CONSÉCUTIVES (même page, l'une sous l'autre) réunies
// en UNE zone qui donne leur nombre. Le taux reste sous 100 % : la zone demeure.
function groupGuesses(zones: ReportZone[]): ReportZone[] {
  const out: ReportZone[] = [];
  for (const z of zones) {
    const prev = out[out.length - 1];
    if (
      prev &&
      z.kind === "layout_guess" &&
      (prev.kind === "layout_guess" || prev.kind === "layout_guess_group") &&
      prev.page === z.page &&
      z.box.y >= prev.box.y &&
      z.box.y - (prev.box.y + prev.box.h) <= 1.5 * z.box.h &&
      z.box.x < prev.box.x + prev.box.w &&
      prev.box.x < z.box.x + z.box.w
    ) {
      const box = union([prev.box, z.box]);
      out[out.length - 1] = {
        kind: "layout_guess_group",
        page: z.page,
        box: { x: box.x, y: box.y, w: box.w, h: box.h },
        excerpt: prev.excerpt,
        count: (prev.count ?? 1) + 1,
        lines: [...(prev.lines ?? [prev.excerpt]), z.excerpt],
      };
    } else out.push(z);
  }
  return out;
}

function joinDropCapsAndSuperscripts(page: number, frags: Fragment[], report: ImportReport): Fragment[] {
  const sizes = frags.flatMap((f) => f.runs.map((r) => r.size)).sort((a, b) => a - b);
  const median = sizes[Math.floor(sizes.length / 2)] ?? 12;
  let out = [...frags];
  const zone = (b: Box, kind: ZoneKind, excerpt: string) =>
    report.zones.push({ kind, page, box: { x: b.x, y: b.y, w: b.w, h: b.h }, excerpt: excerpt.slice(0, 60) });
  for (const f of frags)
    for (const cap of f.runs) {
      if (!/^\p{L}$/u.test(cap.text.trim()) || cap.size < 2 * median) continue;
      const g = out.find(
        (o) =>
          o.runs[0] !== cap &&
          o.x >= right(cap) - 2 &&
          o.x <= right(cap) + 0.6 * cap.size &&
          o.y >= cap.y - 3 &&
          o.y <= cap.y + 0.5 * cap.h &&
          /^\p{Ll}/u.test(o.text),
      );
      if (!g) continue;
      const first = [...g.runs].sort((a, b) => a.x - b.x)[0]!;
      const glued: Run = { ...first, text: cap.text.trim() + first.text, x: cap.x, w: right(first) - cap.x };
      const joined = makeFragment(
        page,
        g.runs.map((r) => (r === first ? glued : r)),
      );
      const rest = f.runs.filter((r) => r !== cap);
      out = out.flatMap((o) =>
        o === g ? [joined] : o === f ? (rest.length ? [makeFragment(page, rest)] : []) : [o],
      );
      zone(joined, "drop_cap", joined.text);
    }
  for (const s of [...out]) {
    if (s.text.trim().length > 3 || !/^[\p{L}\p{N}*†]+$/u.test(s.text.trim())) continue;
    const g = out.find(
      (o) =>
        o !== s &&
        s.size <= 0.9 * o.size &&
        s.x >= o.x &&
        s.x <= right(o) &&
        s.y < o.y + 0.4 * o.h &&
        s.y >= o.y - 0.6 * o.h,
    );
    if (!g) continue;
    const before = g.runs.find((r) => Math.abs(right(r) - s.x) <= 2);
    if (before) {
      const runs = [...g.runs, ...s.runs].sort((a, b) => a.x - b.x);
      const joined = makeFragment(page, runs);
      out = out.filter((o) => o !== s).map((o) => (o === g ? joined : o));
      zone(joined, "superscript", s.text.trim());
    } else zone(s, "superscript", s.text.trim()); // laissé en place : jamais silencieux
  }
  return out;
}

// Texte jamais vu à l'écran (PDF Word réel word_4 : « 00726 » dessiné sous « Potage du jour ») : invisible, hors page,
// ou recouvert aux quatre cinquièmes au moins par un autre texte plus grand. Écarté de la reconstruction, compté
// dans le texte source (le taux baisse) et signalé en zone à vérifier.
export function coveredRuns(page: PdfPage): Set<Run> {
  const out = new Set<Run>();
  const runs = page.runs.filter((r) => r.text.trim() && !r.hidden);
  for (const r of runs) {
    const area = Math.max(1, r.w * r.h);
    for (const o of runs) {
      if (o === r || out.has(o) || o.w * o.h <= area) continue;
      const ox = Math.min(right(r), right(o)) - Math.max(r.x, o.x);
      const oy = Math.min(bottom(r), bottom(o)) - Math.max(r.y, o.y);
      if (ox > 0 && oy > 0 && ox * oy >= 0.8 * area) {
        out.add(r);
        break;
      }
    }
  }
  return out;
}

export function fragments(page: PdfPage): Fragment[] {
  const runs = page.runs
    .filter((r) => r.text.trim() && !r.hidden && !r.rotated)
    .sort((a, b) => baseline(a) - baseline(b) || a.x - b.x);
  const lines: Run[][] = [];
  for (const run of runs) {
    const line = lines.find(
      (l) => Math.abs(baseline(l[0]!) - baseline(run)) <= 0.35 * Math.min(l[0]!.size, run.size),
    );
    if (line) line.push(run);
    else lines.push([run]);
  }
  const out: Fragment[] = [];
  for (const line of lines) {
    line.sort((a, b) => a.x - b.x);
    let current: Run[] = [];
    for (const run of line) {
      const prev = current[current.length - 1];
      const gap = prev ? run.x - right(prev) : 0;
      const markerOnly = current.length > 0 && MARKER_ONLY.test(textOf(current)) && gap < 4 * run.size;
      if (prev && gap > Math.max(0.9 * run.size, 6) && !markerOnly) {
        out.push(makeFragment(page.number, current));
        current = [];
      }
      current.push(run);
    }
    if (current.length) out.push(makeFragment(page.number, current));
  }
  // Puce dessinée : petite forme juste à gauche du premier fragment d'une ligne, centrée sur sa hauteur.
  for (const f of out) {
    const dot = page.dots.find(
      (d) =>
        right(d) <= f.x + 1 &&
        f.x - right(d) <= 3 * f.size &&
        d.y + d.h / 2 > f.y &&
        d.y + d.h / 2 < bottom(f),
    );
    if (dot) f.bullet = { x: dot.x, filled: dot.filled };
  }
  // Souligné (relecture2, geste 08/12) : trait fin juste sous la ligne de base, sur au moins 80 % du morceau, et qui
  // ne dépasse pas la ligne de texte (une bordure de tableau sous le texte d'une cellule court sur toute la cellule).
  for (const f of out)
    for (const r of f.runs) {
      const base = baseline(r);
      r.underline = page.rules.some(
        (l) =>
          l.h <= 1.5 &&
          l.x >= f.x - 0.5 * f.size &&
          right(l) <= right(f) + 0.5 * f.size &&
          l.y >= base - 0.05 * r.size &&
          l.y <= base + 0.35 * r.size &&
          Math.min(right(l), right(r)) - Math.max(l.x, r.x) >= 0.8 * r.w,
      );
    }
  // Puce écrite en GLYPHE (pi geste 08/12 B1, PDF LibreOffice et Word) : un seul caractère de puce, souvent d'une police
  // symbole sans table Unicode (zone privée, U+FFFD) ou mal encodé (« § », « Ø », « ü », « o » de Wingdings et Courier),
  // seul en début de ligne et suivi de texte sur la même ligne : c'est la puce de ce texte, pas une colonne de tableau ni
  // un « texte illisible ».
  const glyphs = new Set<Fragment>();
  for (const g of out) {
    if (!BULLET_GLYPH.test(g.text) || g.runs.length !== 1) continue;
    const line = out.filter((o) => o !== g && Math.abs(baseline(o) - baseline(g)) <= 0.35 * o.size);
    if (line.some((o) => right(o) <= g.x + 1)) continue; // pas en début de ligne
    const next = line.filter((o) => o.x >= right(g) - 1).sort((a, b) => a.x - b.x)[0];
    if (!next || next.bullet || next.x - right(g) > 3.5 * next.size) continue;
    next.bullet = { x: g.x, filled: true };
    glyphs.add(g);
  }
  return out.filter((f) => !glyphs.has(f));
}

const IMAGE_WIDTHS = richTextSchema.width as number[];
const BULLET_GLYPH = /^[\uE000-\uF8FF\uFFFD•◦▪▫‣⁃●○■□∙·–—*§Øüo➢➤►✓✔❖❑]$/u;

// ---------- 2. en-têtes et pieds répétés ----------

function repeatedKeys(pages: { page: PdfPage; frags: Fragment[] }[]): Set<string> {
  const keys = new Set<string>();
  if (pages.length < 2) return keys;
  const count = new Map<string, Set<number>>();
  for (const { page, frags } of pages) {
    for (const f of frags) {
      if (f.y > page.height * 0.14 && bottom(f) < page.height * 0.86) continue;
      const key = `${Math.round(f.y / 6)}|${f.text.replace(/\d+/g, "#")}`;
      if (!count.has(key)) count.set(key, new Set());
      count.get(key)!.add(page.number);
    }
  }
  for (const [key, set] of count) if (set.size >= Math.max(2, Math.ceil(pages.length * 0.6))) keys.add(key);
  return keys;
}

// ---------- 3. tableaux tracés ----------

function cluster(values: number[], tolerance: number): number[] {
  const sorted = [...values].sort((a, b) => a - b);
  const out: number[] = [];
  for (const v of sorted) {
    const last = out[out.length - 1];
    if (last !== undefined && v - last <= tolerance) continue;
    out.push(v);
  }
  return out;
}

function touches(a: Box, b: Box, pad = 2): boolean {
  return a.x - pad <= right(b) && b.x - pad <= right(a) && a.y - pad <= bottom(b) && b.y - pad <= bottom(a);
}

function ruledTables(page: PdfPage, frags: Fragment[]): { tables: TableElement[]; used: Set<Fragment> } {
  const rules = page.rules;
  const parent = rules.map((_, i) => i);
  const find = (i: number): number => (parent[i] === i ? i : (parent[i] = find(parent[i]!)));
  for (let i = 0; i < rules.length; i++)
    for (let j = i + 1; j < rules.length; j++) if (touches(rules[i]!, rules[j]!)) parent[find(i)] = find(j);
  const groups = new Map<number, Box[]>();
  rules.forEach((r, i) => {
    const k = find(i);
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k)!.push(r);
  });
  const tables: TableElement[] = [];
  const used = new Set<Fragment>();
  for (const group of groups.values()) {
    const horizontal = group.filter((r) => r.w > r.h);
    const vertical = group.filter((r) => r.h >= r.w);
    if (horizontal.length < 2 || vertical.length < 2) continue;
    const xs = cluster(
      vertical.map((r) => r.x + r.w / 2),
      3,
    );
    const ys = cluster(
      horizontal.map((r) => r.y + r.h / 2),
      3,
    );
    if (xs.length < 2 || ys.length < 2 || (xs.length - 1) * (ys.length - 1) < 2) continue;
    const box = union(group);
    const rows: Fragment[][][] = ys.slice(0, -1).map(() => xs.slice(0, -1).map(() => [] as Fragment[]));
    for (const f of frags) {
      const cx = f.x + f.w / 2;
      const cy = f.y + f.h / 2;
      if (cx < box.x || cx > right(box) || cy < box.y || cy > bottom(box)) continue;
      const c = xs.findIndex((x, i) => i < xs.length - 1 && cx >= x && cx < xs[i + 1]!);
      const r = ys.findIndex((y, i) => i < ys.length - 1 && cy >= y && cy < ys[i + 1]!);
      if (c < 0 || r < 0) continue;
      rows[r]![c]!.push(f);
      used.add(f);
    }
    // En-tête : première ligne toute en gras, ET du texte non gras ailleurs (un tableau tout en gras n'a pas d'en-tête).
    const header =
      rows[0]!.every((cell) => cell.length > 0 && cell.every((f) => f.runs.every((x) => x.bold))) &&
      rows.slice(1).some((row) => row.some((cell) => cell.some((f) => f.runs.some((x) => !x.bold))));
    tables.push({ kind: "table", page: page.number, ...box, rows, header, ruled: true });
  }
  return { tables, used };
}

// ---------- 3 bis. tableaux à traits horizontaux seuls (PDF Word réels, 08/12) ----------
// Lignes séparées par des filets horizontaux de même étendue, sans filet vertical : chaque bande entre deux filets est
// une ligne du tableau, les colonnes sont les départs de texte communs aux bandes. Sans cela, la découpe XY lisait la
// colonne des jours entière puis celle des plats (ordre faux). La bande au-dessus du premier filet et celle sous le
// dernier sont des lignes seulement si elles ont la même structure de colonnes.

function ruleRowTables(
  page: PdfPage,
  frags: Fragment[],
  contentWidth: number,
): { tables: TableElement[]; used: Set<Fragment> } {
  const tables: TableElement[] = [];
  const used = new Set<Fragment>();
  // Filets bout à bout sur une même hauteur (Word trace un segment par cellule) réunis ; soulignés (trait juste sous
  // la ligne de base d'un texte qu'il couvre) écartés.
  const segments = page.rules
    .filter((r) => r.w > 8 * r.h && r.h <= 2)
    .filter(
      (r) =>
        !frags.some(
          (f) =>
            r.y >= baseline(f) - 0.05 * f.size &&
            r.y <= baseline(f) + 0.35 * f.size &&
            Math.min(right(r), right(f)) - Math.max(r.x, f.x) >= 0.6 * r.w,
        ),
    )
    .sort((a, b) => a.y - b.y || a.x - b.x);
  const merged: Box[] = [];
  for (const s of segments) {
    const m = merged.find((m) => Math.abs(m.y - s.y) <= 1 && s.x - right(m) <= 2 && right(s) >= m.x - 2);
    if (m) {
      const x = Math.min(m.x, s.x);
      m.w = Math.max(right(m), right(s)) - x;
      m.x = x;
    } else merged.push({ ...s });
  }
  const rules = merged.filter((r) => r.w >= 0.5 * contentWidth);
  const groups: Box[][] = [];
  for (const r of rules) {
    const g = groups.find((g) => Math.abs(g[0]!.x - r.x) <= 3 && Math.abs(right(g[0]!) - right(r)) <= 3);
    if (g) g.push(r);
    else groups.push([r]);
  }
  for (const group of groups) {
    const ys = cluster(
      group.map((r) => r.y + r.h / 2),
      2,
    );
    if (ys.length < 3) continue;
    const x0 = group[0]!.x;
    const x1 = right(group[0]!);
    const inside = (f: Fragment) => f.x >= x0 - 2 && right(f) <= x1 + 2 && !used.has(f);
    const between = (a: number, b: number) =>
      frags.filter((f) => inside(f) && f.y + f.h / 2 > a && f.y + f.h / 2 < b);
    const heights = ys.slice(1).map((y, i) => y - ys[i]!);
    const inner = ys.slice(1).map((y, i) => between(ys[i]!, y));
    if (inner.some((band) => !band.length)) continue;
    const columns = cluster(
      inner.flat().map((f) => f.x),
      4,
    ).filter(
      (x) => inner.filter((band) => band.some((f) => Math.abs(f.x - x) <= 4)).length >= inner.length / 2,
    );
    if (columns.length < 2) continue;
    const cellsOf = (band: Fragment[]) =>
      columns.map((x, c) =>
        band.filter((f) => f.x >= x - 4 && (c === columns.length - 1 || f.x < columns[c + 1]! - 4)),
      );
    const shaped = (band: Fragment[]) => {
      const cells = cellsOf(band);
      return cells.filter((c) => c.length).length >= 2 && cells.flat().length === band.length;
    };
    if (!inner.every(shaped)) continue;
    // Bandes extérieures : lignes CONTIGUËS au filet (interligne ordinaire), jamais un titre plus loin.
    const tallest = Math.max(...heights);
    const grow = (edge: number, down: boolean) => {
      const out: Fragment[] = [];
      const candidates = frags
        .filter((f) => inside(f) && (down ? f.y >= edge - 1 : bottom(f) <= edge + 1))
        .sort((a, b) => (down ? a.y - b.y : bottom(b) - bottom(a)));
      let reach = edge;
      for (const f of candidates) {
        const gap = down ? f.y - reach : reach - bottom(f);
        if (
          gap > (out.length ? 0.9 : 1.5) * f.size ||
          Math.abs((down ? bottom(f) : f.y) - edge) > 1.5 * tallest
        )
          break;
        out.push(f);
        reach = down ? Math.max(reach, bottom(f)) : Math.min(reach, f.y);
      }
      return out;
    };
    const above = grow(ys[0]!, false);
    const below = grow(ys[ys.length - 1]!, true);
    const bands = [
      ...(above.length && shaped(above) ? [above] : []),
      ...inner,
      ...(below.length && shaped(below) ? [below] : []),
    ];
    const rows = bands.map(cellsOf);
    bands.flat().forEach((f) => used.add(f));
    const header =
      rows[0]!.every((cell) => cell.length > 0 && cell.every((f) => f.runs.every((x) => x.bold))) &&
      rows.slice(1).some((row) => row.some((cell) => cell.some((f) => f.runs.some((x) => !x.bold))));
    tables.push({
      kind: "table",
      page: page.number,
      ...union([...group, ...bands.flat()]),
      rows,
      header,
      ruled: true,
    });
  }
  return { tables, used };
}

// Fin de ligne VOULUE (PDF Word réels, 08/12 : lignes courtes centrées d'un menu, plats d'une cellule) : il restait sur la
// ligne assez de place pour le premier mot de la suivante ; un traitement de texte l'y aurait mise. Largeur du mot estimée
// large (0,6 × corps par caractère), pour ne couper qu'à coup sûr.
// `margin` : largeur estimée majorée (moyenne des caractères de la ligne : un mot en lettres larges, « accompagne »,
// est sous-estimé ; revue de code e.pdf). Entre 1 et 1,3 fois : décision douteuse, voir endedOnPurpose.
function hardBreak(last: Fragment, next: Fragment, slack: number, margin = 1.3): boolean {
  // Mot coupé en fin de ligne (lettre puis tiret) : la suite est la même phrase. « CHF 18.- » n'est pas une coupure.
  if (/\p{L}[-\u00AD\u2010\u2011]$/u.test(last.text)) return false;
  // Largeur RÉELLE du premier mot (part de la largeur mesurée de la ligne), plus une espace : s'il tenait, la fin de
  // ligne est voulue.
  // Largeur moyenne d'une LETTRE : les blancs (un quart d'em environ) retirés de la largeur de la ligne.
  const word = (/^\S+/.exec(next.text)?.[0] ?? "").length;
  const blanks = (next.text.match(/\s/g) ?? []).length;
  const blank = (next.runs[0]?.spaceEm ?? 0.25) * next.size;
  const letters = Math.max(1, next.text.length - blanks);
  const wordWidth = (Math.max(next.w - blanks * blank, next.w / 2) * word) / letters;
  return slack > margin * wordWidth + 0.5 * next.size;
}

// ---------- 4. tableaux sans traits ----------

function unruledTables(page: PdfPage, frags: Fragment[], contentWidth: number) {
  const rows: Fragment[][] = [];
  for (const f of [...frags].sort((a, b) => baseline(a) - baseline(b) || a.x - b.x)) {
    const row = rows.find((r) => Math.abs(baseline(r[0]!) - baseline(f)) <= 0.35 * f.size);
    if (row) row.push(f);
    else rows.push([f]);
  }
  rows.sort((a, b) => baseline(a[0]!) - baseline(b[0]!));
  const tables: TableElement[] = [];
  const used = new Set<Fragment>();
  let i = 0;
  while (i < rows.length) {
    let j = i;
    while (
      j < rows.length &&
      rows[j]!.length >= 2 &&
      (j === i || baseline(rows[j]![0]!) - baseline(rows[j - 1]![0]!) <= 3 * rows[j]![0]!.size)
    )
      j++;
    const group = rows.slice(i, j);
    i = j > i ? j : i + 1;
    if (group.length < 2) continue;
    const columns = cluster(
      group.flat().map((f) => f.x),
      4,
    );
    const aligned = group.every((row) => {
      const cols = row.map((f) => columns.findIndex((x) => Math.abs(x - f.x) <= 4));
      return cols.every((c) => c >= 0) && new Set(cols).size === cols.length;
    });
    const widths = group
      .flat()
      .map((f) => f.w)
      .sort((a, b) => a - b);
    const median = widths[Math.floor(widths.length / 2)] ?? 0;
    if (!aligned || columns.length < 2 || (columns.length < 3 && median >= 0.35 * contentWidth)) continue;
    const matrix = group.map((row) => columns.map((x) => row.filter((f) => Math.abs(f.x - x) <= 4)));
    group.flat().forEach((f) => used.add(f));
    tables.push({
      kind: "table",
      page: page.number,
      ...union(group.flat()),
      rows: matrix,
      header: false,
      ruled: false,
    });
  }
  return { tables, used };
}

// ---------- 5. ordre de lecture : découpe XY récursive ----------

function gaps(intervals: [number, number][], min: number): [number, number][] {
  const sorted = [...intervals].sort((a, b) => a[0] - b[0]);
  const out: [number, number][] = [];
  let end = sorted[0]?.[1] ?? 0;
  for (const [s, e] of sorted.slice(1)) {
    if (s - end >= min) out.push([end, s]);
    end = Math.max(end, e);
  }
  return out;
}

function splitBy(items: Element[], cuts: [number, number][], axis: "x" | "y"): Element[][] {
  const groups: Element[][] = cuts.map(() => []).concat([[]]);
  for (const item of items) {
    const start = axis === "x" ? item.x : item.y;
    const idx = cuts.findIndex(([a]) => start < a);
    groups[idx < 0 ? cuts.length : idx]!.push(item);
  }
  return groups.filter((g) => g.length);
}

function verticalCuts(items: Element[]): [number, number][] {
  return gaps(
    items.map((i) => [i.x, right(i)]),
    8,
  );
}

function order(items: Element[], frame: Box, depth = 0): Placed[] {
  if (items.length <= 1 || depth > 40) return items.map((i) => ({ ...i, frame }));
  const vertical = verticalCuts(items);
  if (vertical.length) {
    return splitBy(items, vertical, "x").flatMap((g) => order(g, union(g), depth + 1));
  }
  const horizontal = gaps(
    items.map((i) => [i.y, bottom(i)]),
    0.5,
  );
  if (!horizontal.length)
    return [...items].sort((a, b) => a.y - b.y || a.x - b.x).map((i) => ({ ...i, frame }));
  // Bandes horizontales ; deux bandes voisines coupées par la MÊME gouttière restent ensemble (paragraphes de deux
  // colonnes dont les blancs tombent à la même hauteur : on lit la colonne de gauche entière, puis celle de droite).
  const bands = splitBy(items, horizontal, "y");
  const merged: Element[][] = [];
  for (const band of bands) {
    const last = merged[merged.length - 1];
    const a = last ? verticalCuts(last) : [];
    const b = verticalCuts(band);
    const sameGutter = a.length && b.length && a.some(([s, e]) => b.some(([s2, e2]) => s2 < e && s < e2));
    // Fin d'une colonne plus longue que l'autre : chaque élément de la bande reste d'un côté de chaque gouttière de la
    // précédente. Une ligne de gauche ne doit pas atteindre le DÉBUT de la colonne de droite (e) ; elle peut dépasser le
    // bord mesuré (s), qui n'est que la ligne la plus longue déjà vue (texte en drapeau : pi2-M1, PDF de la revue).
    // Seulement du texte, et à moins d'une ligne de la bande précédente : un tableau ou un paragraphe qui SUIT la zone
    // en colonnes (après un blanc) n'est pas une fin de colonne.
    const lastBottom = last ? Math.max(...last.map(bottom)) : 0;
    const top = Math.min(...band.map((i) => i.y));
    const inColumn =
      a.length &&
      !b.length &&
      band.every((i) => i.kind === "text" && top - lastBottom < 1.2 * (i as Fragment).size) &&
      band.every((i) => a.every(([, e]) => right(i) <= e - 1 || i.x >= e - 1));
    if (last && (sameGutter || inColumn)) last.push(...band);
    else merged.push([...band]);
  }
  if (merged.length === 1 && verticalCuts(merged[0]!).length === 0)
    return [...items].sort((a, b) => a.y - b.y || a.x - b.x).map((i) => ({ ...i, frame }));
  return merged.flatMap((g) => order(g, frame, depth + 1));
}

// ---------- 6. blocs ----------

const BULLET = /^([•◦▪▫‣⁃●○■□∙·\-–—*])\s+/u;
const NUMBER = /^(\d{1,3}|[a-zA-Z]|[ivxIVX]{1,4})[.)]\s+/u;

interface Block {
  type: "p" | "h" | "li" | "table" | "image";
  level: number; // titre 1-3 ; niveau d'imbrication d'une puce (0…)
  ordered: boolean;
  lines: Fragment[];
  align: "" | "center" | "right" | "justify";
  element?: TableElement | ImageElement;
  frame: Box;
  markerX: number;
}

const escape = (s: string) =>
  s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

function chromatic(color: string | null): string | null {
  if (!color) return null;
  const n = parseInt(color.slice(1), 16);
  const rgb = [(n >> 16) & 255, (n >> 8) & 255, n & 255];
  return Math.max(...rgb) - Math.min(...rgb) > 40 ? color : null;
}

function inlineHtml(runs: Run[], opts: { heading: boolean }): string {
  // Morceaux voisins de même mise en forme réunis ; blancs entre morceaux comme dans textOf.
  const pieces: { text: string; bold: boolean; italic: boolean; underline: boolean; color: string | null }[] =
    [];
  runs.forEach((r, i) => {
    const prev = runs[i - 1];
    let text = r.text.replace(/\s+/g, " ");
    if (
      prev &&
      !/\s$/.test(prev.text) &&
      !/^\s/.test(text) &&
      spaceBetween(prev, r) &&
      Math.abs(baseline(r) - baseline(prev)) < r.size
    )
      text = ` ${text}`;
    const piece = {
      text,
      bold: r.bold && !opts.heading,
      italic: r.italic,
      underline: !!r.underline,
      color: chromatic(r.color),
    };
    const last = pieces[pieces.length - 1];
    if (
      last &&
      last.bold === piece.bold &&
      last.italic === piece.italic &&
      last.underline === piece.underline &&
      last.color === piece.color
    )
      last.text += text;
    else pieces.push(piece);
  });
  return pieces
    .filter((p) => p.text)
    .map((p) => {
      // Blancs de tête et de fin hors de la marque (« chez <strong>Acme</strong> », pas « chez<strong> Acme »).
      const [, lead, core, trail] = /^(\s*)([\s\S]*?)(\s*)$/.exec(p.text)!;
      let html = escape(core!);
      if (html && p.color) html = `<span style="color:${p.color}">${html}</span>`;
      if (html && p.italic) html = `<em>${html}</em>`;
      if (html && p.underline) html = `<u>${html}</u>`;
      if (html && p.bold) html = `<strong>${html}</strong>`;
      return `${lead}${html}${trail}`;
    })
    .join("");
}

// Lignes d'un bloc réunies : mot coupé en fin de ligne recollé (« recons-/truction »), sinon un blanc.
function joinLines(lines: Fragment[], report: ImportReport, stripMarker: boolean): Run[] {
  const zone = (line: Fragment, excerpt: string) =>
    report.zones.push({
      kind: "rejoined_word",
      page: line.page,
      box: { x: line.x, y: line.y, w: line.w, h: line.h },
      excerpt,
    });
  const runs: Run[] = [];
  lines.forEach((line, i) => {
    let lineRuns = line.runs.map((r) => ({ ...r }));
    if (i === 0 && stripMarker) {
      const text = line.text;
      const m = line.bullet ? null : (BULLET.exec(text) ?? NUMBER.exec(text));
      if (m) {
        let drop = m[0].trimEnd().length;
        report.marks += m[0].replace(/\s/g, "").length; // « 1. », « • » : rendus par la liste elle-même
        lineRuns = lineRuns
          .map((r) => {
            const t = r.text.replace(/^\s+/, "");
            const cut = Math.min(drop, t.length);
            drop -= cut;
            return { ...r, text: t.slice(cut) };
          })
          .filter((r) => r.text.trim());
        if (lineRuns[0]) lineRuns[0].text = lineRuns[0].text.replace(/^\s+/, "");
      }
    }
    const last = runs[runs.length - 1];
    if (last && lineRuns[0]) {
      const tail = runs
        .map((r) => r.text)
        .join("")
        .replace(/\s+$/, "");
      const hyphen = /\p{L}([-\u00AD\u2010])$/u.exec(tail)?.[1];
      if (hyphen && hyphen !== "\u00AD" && /^\s*\p{Lu}/u.test(lineRuns[0].text)) {
        // Mot composé à majuscule (Saint-/Gall, Neuchâtel-/Ville) : le tiret est GARDÉ, sans blanc (cs4-M1).
        last.text = last.text.replace(/\s+$/, "");
        lineRuns[0] = { ...lineRuns[0], text: lineRuns[0].text.replace(/^\s+/, ""), x: right(last) };
      } else if (hyphen && /^\s*\p{Ll}/u.test(lineRuns[0].text)) {
        // Césure CERTAINE (trait d'union conditionnel U+00AD) : recollée sans zone. Tiret ordinaire : césure OU mot
        // composé (« rendez-vous »), indiscernables dans le PDF : recollé, mais le mot est CITÉ dans une zone (cs4-M1).
        if (hyphen !== "\u00AD") {
          const head = /\S*$/.exec(tail.slice(0, -1))?.[0] ?? "";
          const rest = /^\s*(\S*)/.exec(lineRuns[0].text)?.[1] ?? "";
          zone(line, `${head}${rest.replace(/[.,;:!?)]+$/, "")}`);
        }
        last.text = last.text.replace(/\s+$/, "").slice(0, -1);
        report.marks += 1; // tiret de coupure retiré au recollage
        lineRuns[0] = { ...lineRuns[0], text: lineRuns[0].text.replace(/^\s+/, "") };
        lineRuns[0] = { ...lineRuns[0], text: lineRuns[0].text, x: right(last) };
        report.joined += 1;
      } else {
        const sep = line.breakBefore ? LINE_BREAK : " ";
        lineRuns[0] = { ...lineRuns[0], text: `${sep}${lineRuns[0].text.replace(/^\s+/, "")}` };
      }
    }
    runs.push(...lineRuns);
  });
  runs.forEach((r) => {
    report.marks += (r.text.match(/\u00AD/g) ?? []).length; // trait d'union conditionnel
    r.text = r.text.replace(/\u00AD/g, "");
  });
  return runs;
}

function alignOf(lines: Fragment[], frame: Box): Block["align"] {
  const left = Math.min(...lines.map((l) => l.x)) - frame.x;
  const rightMargin = right(frame) - Math.max(...lines.map(right));
  if (frame.w < 50) return "";
  // Tolérance du centré proportionnelle au cadre (PDF Word réel word_4 : centres décalés de 2,5 pt sur 336).
  const tolerance = Math.max(4, 0.02 * frame.w);
  const sameStart =
    lines.length >= 2 && Math.max(...lines.map((l) => l.x)) - Math.min(...lines.map((l) => l.x)) <= 1;
  if (
    !sameStart && // un paragraphe en retrait des deux côtés n'est pas centré
    lines.every((l) => Math.abs(l.x - frame.x - (right(frame) - right(l))) <= tolerance) &&
    left > 15
  )
    return "center";
  // Lignes de largeurs très différentes sur un MÊME centre (le cadre supposé peut être décalé : marges inégales, word_1).
  const centers = lines.map((l) => l.x + l.w / 2);
  const widths = lines.map((l) => l.w);
  if (
    lines.length >= 2 &&
    // La plus courte ligne loin de la marge : à gauche, la dernière ligne courte repart de la marge.
    lines.reduce((a, b) => (b.w < a.w ? b : a)).x > frame.x + 15 &&
    !sameStart &&
    Math.max(...centers) - Math.min(...centers) <= 2 &&
    Math.max(...widths) - Math.min(...widths) > 4 * lines[0]!.size
  )
    return "center";
  if (rightMargin <= 3 && left > 40 && lines.every((l) => Math.abs(right(l) - right(frame)) <= 3))
    return "right";
  // Justifié : au moins trois lignes, toutes sauf la dernière au même bord droit (± 1 pt) ET au même bord gauche, la
  // dernière plus courte. Un texte en drapeau n'a jamais trois fins de ligne au point près.
  const full = lines.slice(0, -1);
  if (
    lines.length >= 3 &&
    Math.max(...full.map(right)) - Math.min(...full.map(right)) <= 1 &&
    Math.max(...full.map((l) => l.x)) - Math.min(...full.map((l) => l.x)) <= 1 &&
    lines[lines.length - 1]!.w < full[0]!.w - 2 * lines[0]!.size
  )
    return "justify";
  return "";
}

export function reconstruct(model: PdfModel): Reconstruction {
  const pageFrames = new Map<number, Box>();
  const report: ImportReport = {
    pages: model.pages.length,
    sourceChars: 0,
    headings: 0,
    lists: 0,
    tables: 0,
    images: 0,
    repeated: 0,
    joined: 0,
    zones: [],
    unreadableChars: 0,
    oversizedImages: 0,
    marks: 0,
  };
  // Filigrane horizontal (« BROUILLON » géant et pâle) : écarté comme un filigrane pivoté, jamais pris pour un titre.
  const allSizes = model.pages
    .flatMap((p) => p.runs.filter((r) => r.text.trim()).map((r) => r.size))
    .sort((a, b) => a - b);
  const medianSize = allSizes[Math.floor(allSizes.length / 2)] ?? 12;
  for (const p of model.pages)
    for (const r of p.runs) if (r.size >= 3 * medianSize && (luminance(r.color) ?? 0) > 0.6) r.rotated = true;
  const perPage = model.pages.map((page) => ({ page, frags: fragments(page) }));
  const repeated = repeatedKeys(perPage);
  const images: PdfImage[] = [];
  const imagePages: number[] = [];
  const imageLayouts: Reconstruction["imageLayouts"] = [];
  const placed: Placed[] = [];
  for (const { page, frags: all } of perPage) {
    const kept = all.filter((f) => {
      const key = `${Math.round(f.y / 6)}|${f.text.replace(/\d+/g, "#")}`;
      if (repeated.has(key)) {
        report.repeated += 1;
        return false;
      }
      return true;
    });
    // Texte recouvert (hors en-têtes et pieds répétés, déjà retirés) : écarté de son fragment, signalé.
    const covered = coveredRuns(page);
    const hiddenHere = [...page.runs.filter((r) => r.text.trim() && r.hidden)];
    let frags = kept.flatMap((f) => {
      const keep = f.runs.filter((r) => !covered.has(r));
      if (keep.length === f.runs.length) return [f];
      hiddenHere.push(...f.runs.filter((r) => covered.has(r)));
      return keep.length ? [{ ...makeFragment(page.number, keep), bullet: f.bullet }] : [];
    });
    frags = joinDropCapsAndSuperscripts(page.number, frags, report);
    for (const r of page.runs.filter((x) => x.text.trim() && x.rotated)) {
      report.sourceChars += r.text.replace(/\s/g, "").length;
      report.zones.push({
        kind: "watermark",
        page: page.number,
        box: { x: r.x, y: r.y, w: r.w, h: r.h },
        excerpt: r.text.trim().slice(0, 60),
      });
    }
    for (const r of hiddenHere) {
      report.sourceChars += r.text.replace(/\s/g, "").length;
      report.zones.push({
        kind: "hidden_text",
        page: page.number,
        box: { x: r.x, y: r.y, w: r.w, h: r.h },
        excerpt: r.text.trim().slice(0, 60),
      });
    }
    for (const f of frags) {
      // Blancs déduits de la seule position (le PDF n'a là ni glyphe d'espace ni décalage TJ) : correction signalée.
      const sorted = [...f.runs].sort((a, b) => a.x - b.x);
      if (
        sorted.some(
          (r, i) =>
            i > 0 &&
            Math.abs(baseline(r) - baseline(sorted[i - 1]!)) < r.size &&
            !/\s$/.test(sorted[i - 1]!.text) &&
            !/^\s/.test(r.text) &&
            r.spaceBefore === false &&
            !MARKER_ONLY.test(sorted[i - 1]!.text) && // numéro de liste puis tabulation : pas un blanc entre mots
            spaceBetween(sorted[i - 1]!, r),
        )
      )
        report.zones.push({
          kind: "inferred_space",
          page: page.number,
          box: { x: f.x, y: f.y, w: f.w, h: f.h },
          excerpt: f.text.slice(0, 60),
        });
      report.sourceChars += f.text.replace(/\s/g, "").length;
      const bad = f.runs.filter((r) => r.unreadable);
      report.unreadableChars += bad.reduce((n, r) => n + r.text.replace(/\s/g, "").length, 0);
      if (bad.length)
        report.zones.push({
          kind: "unreadable",
          page: page.number,
          box: union(bad),
          excerpt: f.text.slice(0, 60),
        });
    }
    const ruled = ruledTables(page, frags);
    const afterRuled = frags.filter((f) => !ruled.used.has(f));
    const content = afterRuled.length ? union(afterRuled) : { x: 0, y: 0, w: page.width, h: page.height };
    const rowTables = ruleRowTables(page, afterRuled, content.w);
    ruled.tables.push(...rowTables.tables);
    const rest = afterRuled.filter((f) => !rowTables.used.has(f));
    const unruled = unruledTables(page, rest, content.w);
    const text = rest.filter((f) => !unruled.used.has(f));
    // Texte blanc ou très pâle hors d'un fond foncé (blanc sur blanc : invisible) : GARDÉ, signalé à vérifier.
    const fills = page.fills ?? [];
    const onDark = (b: Box) =>
      fills.some(
        (fl) =>
          (luminance(fl.color) ?? 1) < 0.5 &&
          b.x + b.w / 2 >= fl.x &&
          b.x + b.w / 2 <= right(fl) &&
          b.y + b.h / 2 >= fl.y &&
          b.y + b.h / 2 <= bottom(fl),
      );
    for (const f of frags) {
      const pale = f.runs.filter((r) => (luminance(r.color) ?? 0) > 0.85 && !onDark(r));
      if (pale.length)
        report.zones.push({
          kind: "pale_text",
          page: page.number,
          box: union(pale),
          excerpt: f.text.slice(0, 60),
        });
    }
    // Lignes de tableau en aplats colorés, sans traits (relecture2 08/12) : un aplat qui porte au moins deux morceaux de
    // texte côte à côte hors de tout tableau reconnu → « tableau probable », à vérifier (jamais 100 % sans alerte).
    const loose = new Set(text);
    // Aplats voisins d'une même ligne (une cellule chacun) réunis en une bande.
    const bands: Box[] = [];
    for (const fl of [...fills].sort((a, b) => a.y - b.y || a.x - b.x)) {
      const band = bands.find(
        (b) =>
          Math.abs(b.y - fl.y) <= 1 &&
          Math.abs(b.h - fl.h) <= 1 &&
          fl.x - right(b) <= 3 &&
          right(fl) >= b.x - 3,
      );
      if (band) {
        const x = Math.min(band.x, fl.x);
        band.w = Math.max(right(band), right(fl)) - x;
        band.x = x;
      } else bands.push({ x: fl.x, y: fl.y, w: fl.w, h: fl.h });
    }
    const probable = bands.filter((fl) => {
      const inside = [...loose].filter(
        (f) =>
          f.x + f.w / 2 >= fl.x &&
          f.x + f.w / 2 <= right(fl) &&
          f.y + f.h / 2 >= fl.y &&
          f.y + f.h / 2 <= bottom(fl),
      );
      return inside.some((a) =>
        inside.some((b) => b !== a && Math.abs(baseline(a) - baseline(b)) < 0.5 * a.size),
      );
    });
    if (probable.length)
      report.zones.push({
        kind: "probable_table",
        page: page.number,
        box: union(probable),
        excerpt: text
          .filter((f) => probable.some((fl) => f.y + f.h / 2 >= fl.y && f.y + f.h / 2 <= bottom(fl)))
          .map((f) => f.text)
          .join(" | ")
          .slice(0, 60),
      });
    // Page « scannée » d'un PDF mixte (pi-M4) : aucune ligne de texte et des images couvrant au moins la moitié de la
    // page. Elle n'est PAS reprise (ni en image de texte, ni en OCR, P4) et le rapport le dit, page par page.
    const area = page.images.reduce((n, i) => n + i.w * i.h, 0);
    const scannedPage = !frags.length && page.images.length > 0 && area >= 0.5 * page.width * page.height;
    if (scannedPage)
      report.zones.push({
        kind: "scanned_page",
        page: page.number,
        box: { x: 0, y: 0, w: page.width, h: page.height },
        excerpt: "",
      });
    const elements: Element[] = [
      ...text.map((f) => ({ ...f, kind: "text" as const })),
      ...ruled.tables,
      ...unruled.tables,
      ...(scannedPage ? [] : page.images).map((image) => ({
        kind: "image" as const,
        page: page.number,
        x: image.x,
        y: image.y,
        w: image.w,
        h: image.h,
        image,
      })),
    ];
    for (const t of unruled.tables)
      report.zones.push({
        kind: "unruled_table",
        page: page.number,
        box: { x: t.x, y: t.y, w: t.w, h: t.h },
        excerpt: t.rows[0]!.map((c) => c.map((f) => f.text).join(" "))
          .join(" | ")
          .slice(0, 60),
      });
    // Cadre de la page : marges supposées symétriques (gauche du texte le plus à gauche) ; une marge droite « en drapeau »
    // fausserait sinon le centré et le aligné à droite.
    const bounds = elements.length ? union(elements) : content;
    const frame =
      bounds.x < page.width / 3 ? { ...bounds, w: Math.max(bounds.w, page.width - 2 * bounds.x) } : bounds;
    pageFrames.set(page.number, frame);
    placed.push(...order(elements, frame));
  }

  // Taille du corps : médiane pondérée par le nombre de caractères.
  // Cellules comprises : un menu dont le texte est surtout en tableau garde son corps de texte (sinon chaque prix devient
  // un titre).
  const sized = placed
    .flatMap((e) => (e.kind === "text" ? [e as Fragment] : e.kind === "table" ? e.rows.flat(2) : []))
    .flatMap((f) => Array(Math.max(1, Math.min(200, f.text.length))).fill(f.size) as number[])
    .sort((a, b) => a - b);
  const body = sized[Math.floor(sized.length / 2)] ?? 12;

  // Bord droit de référence : celui des lignes du paragraphe et de la suivante (jamais le cadre de la page : un
  // paragraphe étroit, ou une marge droite plus grande, couperait chaque ligne). Texte centré : toute la largeur du cadre.
  // RÈGLE D (Axionyx, 08/12 07h21, tranchée) : ce qui est LU directement sur la géométrie (centrage aux deux marges
  // égales, titre par la taille du corps, fin de ligne nette) n'est pas un doute → pas de zone. Tout ce qui est INFÉRÉ
  // par le contexte (recollage, coupe ou fusion de paragraphe, lettrine, exposant, ligne isolée, tableau probable) crée
  // une zone → jamais 100 %. Zones : layout_guess (ici), drop_cap et superscript (joinDropCapsAndSuperscripts),
  // probable_table, inferred_space. Une ligne qui n'a PAS de fin nette est lue comme la suite de la précédente (lecture
  // ordinaire d'un texte en drapeau, politique A) : ce n'est pas une fusion inférée, pas de zone.
  const guess = (b: Box & { page?: number }, excerpt: string) =>
    report.zones.push({
      kind: "layout_guess",
      page: b.page ?? 1,
      box: { x: b.x, y: b.y, w: b.w, h: b.h },
      excerpt: excerpt.slice(0, 60),
    });
  const endedOnPurpose = (lines: Fragment[], f: Fragment, frame: Box) => {
    const last = lines[lines.length - 1]!;
    const mid = frame.x + frame.w / 2;
    // Deux lignes qui partent du MÊME bord gauche sont un retrait, pas un centrage (relecture2 retraits.pdf).
    const centered =
      Math.abs(last.x + last.w / 2 - mid) <= 4 &&
      Math.abs(f.x + f.w / 2 - mid) <= 4 &&
      last.x > frame.x + 15 &&
      Math.abs(last.x - f.x) > 1;
    const edge = Math.max(right(f), ...lines.map(right));
    const slack = centered ? frame.w - last.w : edge - right(last);
    if (hardBreak(last, f, slack)) return true;
    // Fin NETTE par rapport au cadre de la page (largeur des lignes les plus larges, relecture2 adresses.pdf) : lignes
    // courtes d'une adresse ou d'horaires. Lu sur la géométrie : retour à la ligne dans le paragraphe, sans zone.
    // Seulement une SUITE de lignes courtes (chacune sous 60 % du cadre) : un paragraphe en retrait ou plus étroit que
    // la page garde ses retours automatiques.
    const short = (l: Fragment) => l.w < 0.6 * frame.w;
    // Phrase qui continue (cs5-M1, tranché par Axionyx 07h40) : la ligne ne finit pas par une ponctuation de fin
    // (. : ! ? ;) ET la suivante commence par une minuscule → AUCUN retour à la ligne, la phrase continue ; la ligne
    // courte (encadré étroit, cadre plus petit que la page) reste un doute, signalé.
    if (!centered && short(last) && short(f) && hardBreak(last, f, right(frame) - right(last))) {
      if (/^\p{Ll}/u.test(f.text) && !/[.:!?;]$/.test(last.text.trim()))
        guess(f, `${last.text.slice(-25)} / ${f.text}`);
      else f.breakBefore = true;
    }
    // Fin de ligne douteuse (le mot suivant aurait peut-être tenu) : le texte reste d'un seul tenant (politique
    // conservatrice du 08/12), ce qui est le cas ordinaire d'un texte en drapeau : pas de zone.
    // cs-M2 : la ligne suivante commence LOIN de la marge du paragraphe, centrée, par une majuscule : ce n'est pas la
    // suite d'un retour automatique (qui repart à la marge) mais un nouveau paragraphe centré. Décision signalée.
    const tolerance = Math.max(4, 0.02 * frame.w);
    const startsCentered =
      Math.abs(f.x + f.w / 2 - mid) <= tolerance && f.x > Math.min(...lines.map((l) => l.x)) + 2 * f.size;
    if (startsCentered && /^\p{Lu}/u.test(f.text) && !/[-,\u00AD\u2010]$/.test(last.text)) {
      guess(f, f.text);
      return true;
    }
    return false;
  };
  const blocks: Block[] = [];
  for (const e of placed) {
    if (e.kind !== "text") {
      blocks.push({
        type: e.kind,
        level: 0,
        ordered: false,
        lines: [],
        align: "",
        element: e,
        frame: e.frame,
        markerX: 0,
      });
      continue;
    }
    const f = e as Placed & Fragment;
    const prev = blocks[blocks.length - 1];
    const last = prev?.lines[prev.lines.length - 1];
    const ratio = f.size / body;
    const heading = ratio >= 1.12 && f.text.length < 200;
    const marker = f.bullet ? ["", ""] : (BULLET.exec(f.text) ?? NUMBER.exec(f.text));
    const near =
      last &&
      last.page === f.page &&
      f.y - bottom(last) <= 0.8 * f.size &&
      f.y - bottom(last) > -0.5 * f.size &&
      prev!.frame === e.frame;
    if (heading) {
      if (prev?.type === "h" && near && Math.abs(last!.size - f.size) < 0.5) prev.lines.push(f);
      else
        blocks.push({
          type: "h",
          level: ratio >= 1.75 ? 1 : ratio >= 1.32 ? 2 : 3,
          ordered: false,
          lines: [f],
          align: "",
          frame: e.frame,
          markerX: f.x,
        });
      continue;
    }
    if (marker && f.text.length > marker[0]!.length) {
      const ordered = !f.bullet && !BULLET.test(f.text);
      blocks.push({
        type: "li",
        level: 0,
        ordered,
        lines: [f],
        align: "",
        frame: e.frame,
        markerX: f.bullet?.x ?? f.x,
      });
      continue;
    }
    if (prev?.type === "li" && near && f.x > prev.markerX + 2) {
      prev.lines.push(f);
      continue;
    }
    // Ligne isolée (date, lieu, signature) : l'écart vertical dépasse nettement l'interligne du paragraphe.
    const pitch =
      prev?.type === "p" && prev.lines.length >= 2
        ? prev.lines[prev.lines.length - 1]!.y - prev.lines[prev.lines.length - 2]!.y
        : 0;
    // Sans interligne connu (paragraphe d'une ligne) : plus de 1,6 corps entre deux lignes de base.
    const apart = near && prev?.type === "p" && f.y - last!.y > (pitch > 0 ? 1.3 * pitch : 1.6 * f.size);
    if (apart && !endedOnPurpose(prev!.lines, f, e.frame)) guess(f, f.text);
    if (
      prev?.type === "p" &&
      near &&
      !apart &&
      Math.abs(last!.size - f.size) < 0.15 * f.size &&
      !endedOnPurpose(prev.lines, f, e.frame)
    ) {
      prev.lines.push(f);
      continue;
    }
    // Paragraphe qui CHEVAUCHE le saut de colonne (pi2-M1) : dernière ligne en bas de sa colonne, sans fin de phrase, et
    // suite en haut de la colonne suivante (à droite, même page, même taille), commençant par une minuscule.
    if (
      prev?.type === "p" &&
      last &&
      last.page === f.page &&
      prev.frame !== e.frame &&
      e.frame.x > prev.frame.x + prev.frame.w / 2 &&
      bottom(last) >= bottom(prev.frame) - 1 &&
      f.y <= e.frame.y + 1 &&
      Math.abs(last.size - f.size) < 0.15 * f.size &&
      !/[.!?:;…»"]\s*$/u.test(last.text) &&
      /^\p{Ll}/u.test(f.text)
    ) {
      // Fusion qui contredit un indice (changement de colonne) : inférée, donc signalée (règle D).
      guess(f, `${last.text.slice(-25)} / ${f.text}`);
      prev.lines.push(f);
      prev.frame = e.frame;
      continue;
    }
    // Paragraphe qui CHEVAUCHE le saut de PAGE (revue de code h.pdf) : dernier bloc de la page, sans fin de phrase, suite en tête de
    // la page suivante, même taille, en minuscule. Fusion qui contredit un indice (la page) : signalée (règle D).
    if (
      prev?.type === "p" &&
      last &&
      f.page === last.page + 1 &&
      Math.abs(last.size - f.size) < 0.15 * f.size &&
      !/[.!?:;…»"]\s*$/u.test(last.text) &&
      /^\p{Ll}/u.test(f.text)
    ) {
      guess(f, `${last.text.slice(-25)} / ${f.text}`);
      prev.lines.push(f);
      prev.frame = e.frame;
      continue;
    }
    blocks.push({ type: "p", level: 0, ordered: false, lines: [f], align: "", frame: e.frame, markerX: f.x });
  }

  // Niveaux d'imbrication des puces : retrait par rapport à la première puce de la suite.
  for (let i = 0; i < blocks.length; i++) {
    if (blocks[i]!.type !== "li") continue;
    let j = i;
    while (j < blocks.length && blocks[j]!.type === "li") j++;
    const run = blocks.slice(i, j);
    const xs = cluster(
      run.map((b) => b.markerX),
      6,
    );
    run.forEach(
      (b) =>
        (b.level = Math.min(
          4,
          xs.findIndex((x) => Math.abs(x - b.markerX) <= 6),
        )),
    );
    i = j - 1;
  }

  // Niveaux de titre par RANG des tailles réellement employées (la plus grande → h1, puis h2, puis h3) : un « Titre 1 »
  // de traitement de texte à 14 pt pour un corps de 11 pt est un h2 sous le titre du document, pas un h3 (geste 08/12).
  const headingSizes = [
    ...new Set(blocks.filter((b) => b.type === "h").map((b) => Math.round(b.lines[0]!.size * 2) / 2)),
  ].sort((a, c) => c - a);
  // Sans titre de document (le plus grand titre sous 1,75 × le corps), le premier rang est h2, comme avant.
  const first = (headingSizes[0] ?? 0) / body >= 1.75 ? 1 : 2;
  for (const b of blocks)
    if (b.type === "h")
      b.level = Math.min(3, headingSizes.indexOf(Math.round(b.lines[0]!.size * 2) / 2) + first);

  // Alignements calculés d'abord, puis le centré par CONTEXTE (PDF Word réel word_4) : une ligne aussi large que le texte,
  // à marges égales, entre deux paragraphes centrés, est centrée (seule, elle ne se distingue pas d'un texte à gauche).
  for (const b of blocks) if (b.type === "p" || b.type === "h") b.align = alignOf(b.lines, b.frame);
  blocks.forEach((b, i) => {
    if (b.type !== "p" || b.align) return;
    const before = blocks
      .slice(0, i)
      .reverse()
      .find((o) => o.type === "p" || o.type === "h");
    const after = blocks.slice(i + 1).find((o) => o.type === "p" || o.type === "h");
    const tolerance = Math.max(4, 0.02 * b.frame.w);
    const symmetric = b.lines.every(
      (l) => Math.abs(l.x - b.frame.x - (right(b.frame) - right(l))) <= tolerance,
    );
    // Ou : une ligne sur le même centre (± 2 pt) qu'un paragraphe centré voisin, loin de la marge (mention de bas de page).
    const center = (x: Block) => x.lines[0]!.x + x.lines[0]!.w / 2;
    const sameCenter = [before, after].some(
      (o) =>
        o?.align === "center" &&
        b.lines.every((l) => Math.abs(l.x + l.w / 2 - center(o)) <= 2 && l.x > b.frame.x + 2 * l.size),
    );
    if ((symmetric && before?.align === "center" && after?.align === "center") || sameCenter) {
      b.align = "center";
      guess(b.lines[0]!, b.lines.map((l) => l.text).join(" "));
    }
  });

  let html = "";
  const openLists: { ordered: boolean }[] = [];
  const closeLists = (depth: number) => {
    while (openLists.length > depth) html += `</li></${openLists.pop()!.ordered ? "ol" : "ul"}>`;
  };
  for (const b of blocks) {
    if (b.type !== "li") closeLists(0);
    if (b.type === "h") {
      report.headings += 1;
      const style = b.align ? ` style="text-align:${b.align}"` : "";
      html += `<h${b.level}${style}>${inlineHtml(joinLines(b.lines, report, false), { heading: true })}</h${b.level}>`;
    } else if (b.type === "p") {
      const style = b.align ? ` style="text-align:${b.align}"` : "";
      html += `<p${style}>${inlineHtml(joinLines(b.lines, report, false), { heading: false }).replace(/\s*\uE0B0\s*/g, "<br>")}</p>`;
    } else if (b.type === "li") {
      const depth = b.level + 1;
      closeLists(depth);
      // Liste numérotée collée à une liste à puces (ou l'inverse), au même niveau : deux listes, jamais fusionnées (pi2-M2).
      if (openLists.length === depth && openLists[depth - 1]!.ordered !== b.ordered) closeLists(depth - 1);
      if (openLists.length === depth) html += "</li>";
      while (openLists.length < depth) {
        html += b.ordered ? "<ol>" : "<ul>";
        openLists.push({ ordered: b.ordered });
        if (openLists.length === 1) report.lists += 1;
      }
      html += `<li><p>${inlineHtml(joinLines(b.lines, report, true), { heading: false })}</p>`;
    } else if (b.type === "table") {
      const t = b.element as TableElement;
      report.tables += 1;
      html += "<table>";
      // Fins de ligne de chaque colonne. Une ligne trop longue pour que le mot suivant y tienne reste ambiguë (retour à
      // la ligne ou saisie) ; dans une colonne « liste » (au moins deux tiers des fins sûres sont voulues : un plat par
      // ligne), une suite qui commence par une majuscule est un nouvel élément (PDF Word réel word_3, « Brocolis »).
      const columnBreaks = (t.rows[0] ?? []).map((_, ci) => {
        const nextStarts = t.rows.flatMap((r) => (r[ci + 1] ?? []).map((f) => f.x));
        const decided = new Map<Fragment, boolean>();
        const ambiguous: Fragment[] = [];
        for (const r of t.rows) {
          const lines = [...(r[ci] ?? [])].sort((a, c) => a.y - c.y || a.x - c.x);
          const size = lines[0]?.size ?? 10;
          const cellRight = nextStarts.length ? Math.min(...nextStarts) - 1.5 * size : right(t) - 0.5 * size;
          lines.forEach((l, i) => {
            const prevLine = lines[i - 1];
            if (!prevLine) return;
            const hard = hardBreak(prevLine, l, cellRight - right(prevLine));
            decided.set(l, hard);
            if (!hard && /^\p{Lu}/u.test(l.text) && !/[-,\u00AD\u2010]$/.test(prevLine.text))
              ambiguous.push(l);
          });
        }
        const hardCount = [...decided.values()].filter(Boolean).length;
        if (decided.size >= 3 && hardCount >= (2 / 3) * (decided.size - ambiguous.length) && hardCount > 0)
          for (const l of ambiguous) {
            decided.set(l, true);
            guess(l, l.text);
          }
        return decided;
      });
      t.rows.forEach((row, ri) => {
        html += "<tr>";
        row.forEach((cell) => {
          const tag = ri === 0 && t.header ? "th" : "td";
          const lines = [...cell].sort((a, c) => a.y - c.y || a.x - c.x);
          // Une ligne finie volontairement (place restante pour le mot suivant) ouvre un paragraphe de la cellule.
          // Bord droit utile de la cellule : départ du texte de la colonne suivante (moins la marge des cellules), ou
          // bord du tableau pour la dernière colonne.
          const ci = row.indexOf(cell);
          const breaks = columnBreaks[ci]!;
          const paras: Fragment[][] = [];
          lines.forEach((l, i) => {
            const prevLine = lines[i - 1];
            if (prevLine && !breaks.get(l)) paras[paras.length - 1]!.push(l);
            else paras.push([l]);
          });
          if (!paras.length) paras.push([]);
          html += `<${tag}>${paras
            .map(
              (p) =>
                `<p>${p.length ? inlineHtml(joinLines(p, report, false), { heading: tag === "th" }) : ""}</p>`,
            )
            .join("")}</${tag}>`;
        });
        html += "</tr>";
      });
      html += "</table>";
    } else if (b.type === "image") {
      const img = (b.element as ImageElement).image;
      report.images += 1;
      html += `<p>${IMAGE_MARK}${images.length}⁣</p>`;
      // Taille et place d'origine (geste 08/12 M1 : un logo n'est jamais étendu à toute la largeur) : part de la largeur
      // du cadre, ramenée à la valeur la plus proche du schéma (25 à 100 %), et alignement dans le cadre.
      // Cadre de la PAGE (le cadre de la découpe XY d'une image seule dans sa bande est l'image elle-même : 100 %).
      const pageFrame = pageFrames.get((b.element as ImageElement).page) ?? b.frame;
      const share = (img.w / Math.max(1, pageFrame.w)) * 100;
      const width = IMAGE_WIDTHS.reduce((a, c) => (Math.abs(c - share) < Math.abs(a - share) ? c : a));
      const mid = img.x + img.w / 2 - (pageFrame.x + pageFrame.w / 2);
      const align =
        Math.abs(mid) <= 0.08 * pageFrame.w
          ? "center"
          : mid > 0 && img.x > pageFrame.x + 0.3 * pageFrame.w
            ? "right"
            : "left";
      imageLayouts.push({ width, align: width === 100 ? "center" : align });
      images.push(img);
      imagePages.push((b.element as ImageElement).page);
    }
  }
  closeLists(0);
  report.zones = groupGuesses(report.zones);
  return { html, images, imagePages, imageLayouts, report };
}

export type { Zone };
