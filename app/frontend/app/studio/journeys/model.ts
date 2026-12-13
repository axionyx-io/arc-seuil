// Onglet « Parcours » du Studio (V2-14, ADR-0032) : modèle d'édition. Le document journey v1 (graphe) est montré et
// édité comme une LIGNE : des stations, et des aiguillages dont les voies se rejoignent. On ne câble jamais une flèche :
// la ligne est reconvertie en document à chaque changement (toDocument), et le chemin d'un visiteur se calcule avec
// pathFor (lib/journey.ts), la même fonction que la tablette et que le serveur (épreuves communes). Aucune 2e logique.
import {
  pathFor,
  type JourneyCondition,
  type JourneyDocument,
  type JourneyNode,
  type JourneyEdge,
  type JourneyValue,
} from "@/lib/journey";

export const STEPS = ["identity", "host", "form", "policy", "tasks", "safety", "photo", "summary"] as const;
export type Step = (typeof STEPS)[number];
// Étapes obligatoires sur chaque chemin (Journey::Steps::REQUIRED) : jamais retirées depuis l'éditeur.
export const REQUIRED_STEPS: readonly string[] = ["identity", "host", "summary"];
// Faits du contexte qu'un aiguillage peut lire (Journey::Steps::FACTS) ; policy_due et photo_enabled sont posés par le
// serveur et ne se dessinent pas (la signature due est remise quel que soit le dessin, KIO-05).
export const BRANCH_FACTS = ["returning", "announced", "locale"] as const;
export const LOCALES = ["fr", "de", "en"] as const;
export const POLICY_DOCUMENTS = ["internal", "safety", "privacy"] as const;
// Barème des durées au kiosque, en secondes, par étape (affiné plus tard par les passages réels agrégés).
export const STEP_SECONDS: Record<string, number> = {
  identity: 40,
  host: 20,
  form: 30,
  policy: 45,
  tasks: 30,
  safety: 60,
  photo: 15,
  summary: 10,
};

export interface TypeField {
  key: string;
  label: string;
  kind: string;
  options: { value: string; label: string }[];
}

export interface StationItem {
  kind: "step";
  id: string;
  step: string;
  settings?: Record<string, unknown>;
}
export interface Lane {
  equals: JourneyValue;
  items: LineItem[];
}
export interface BranchItem {
  kind: "branch";
  id: string;
  condition: JourneyCondition;
  lanes: Lane[];
  otherwise: LineItem[];
}
export type LineItem = StationItem | BranchItem;
export type Line = LineItem[];

export class UneditableJourney extends Error {}

// ---------- Document → ligne ----------
export function toLine(document: JourneyDocument): Line {
  const nodes = new Map(document.nodes.map((n) => [n.id, n]));
  const out = new Map<string, JourneyDocument["edges"]>();
  for (const e of document.edges) out.set(e.from, [...(out.get(e.from) ?? []), e]);
  const reach = memoReach(out);
  const order = topoOrder(document, out);
  const start = document.nodes.find((n) => n.kind === "start");
  if (!start) throw new UneditableJourney("no start");

  const walk = (from: string, stop: string | null): Line => {
    const items: Line = [];
    let current: string | null = from;
    for (let guard = 0; current && current !== stop; guard += 1) {
      if (guard > document.nodes.length) throw new UneditableJourney("loop");
      const node: JourneyNode | undefined = nodes.get(current);
      if (!node) throw new UneditableJourney(`unknown ${current}`);
      if (node.kind === "end") return items;
      const edges: JourneyEdge[] = out.get(current) ?? [];
      if (node.kind === "start") {
        current = edges[0]?.to ?? null;
        continue;
      }
      if (node.kind === "step") {
        items.push({
          kind: "step",
          id: node.id,
          step: node.step,
          ...(node.settings ? { settings: node.settings } : {}),
        });
        current = edges[0]?.to ?? null;
        continue;
      }
      const targets = edges.map((e) => e.to);
      const shared = targets.map((t) => reach(t)).reduce((a, b) => new Set([...a].filter((x) => b.has(x))));
      const join = [...shared].sort((a, b) => order.indexOf(a) - order.indexOf(b))[0];
      if (!join) throw new UneditableJourney(`no join after ${node.id}`);
      const lanes = edges
        .filter((e) => e.when !== undefined)
        .map((e) => ({ equals: e.when!.equals, items: walk(e.to, join) }));
      const otherwiseEdge = edges.find((e) => e.when === undefined);
      items.push({
        kind: "branch",
        id: node.id,
        condition: (node as Extract<JourneyNode, { kind: "branch" }>).condition,
        lanes,
        otherwise: otherwiseEdge ? walk(otherwiseEdge.to, join) : [],
      });
      current = join;
    }
    return items;
  };
  return walk(start.id, null);
}

function memoReach(out: Map<string, JourneyDocument["edges"]>) {
  const cache = new Map<string, Set<string>>();
  const reach = (id: string): Set<string> => {
    const known = cache.get(id);
    if (known) return known;
    const set = new Set<string>([id]);
    cache.set(id, set);
    for (const e of out.get(id) ?? []) reach(e.to).forEach((x) => set.add(x));
    return set;
  };
  return reach;
}

function topoOrder(document: JourneyDocument, out: Map<string, JourneyDocument["edges"]>): string[] {
  const seen = new Set<string>();
  const order: string[] = [];
  const visit = (id: string) => {
    if (seen.has(id)) return;
    seen.add(id);
    for (const e of out.get(id) ?? []) visit(e.to);
    order.unshift(id);
  };
  document.nodes.forEach((n) => visit(n.id));
  return order;
}

// ---------- Ligne → document ----------
export function toDocument(line: Line): JourneyDocument {
  const nodes: JourneyNode[] = [{ id: "start", kind: "start" }];
  const edges: JourneyDocument["edges"] = [];
  // Rend l'id d'entrée d'une suite d'éléments, chaînée vers `next`.
  const chain = (items: Line, next: string): string => {
    let target = next;
    for (let i = items.length - 1; i >= 0; i -= 1) {
      const item = items[i];
      if (item.kind === "step") {
        nodes.push({
          id: item.id,
          kind: "step",
          step: item.step,
          ...(item.settings ? { settings: item.settings } : {}),
        });
        edges.push({ from: item.id, to: target });
      } else {
        nodes.push({ id: item.id, kind: "branch", condition: item.condition });
        item.lanes.forEach((lane) =>
          edges.push({ from: item.id, to: chain(lane.items, target), when: { equals: lane.equals } }),
        );
        edges.push({ from: item.id, to: chain(item.otherwise, target) });
      }
      target = item.id;
    }
    return target;
  };
  nodes.push({ id: "end", kind: "end" });
  edges.push({ from: "start", to: chain(line, "end") });
  // Ordre stable et lisible : début, éléments dans l'ordre de la ligne, fin.
  const rank = new Map(flatten(line).map((item, i) => [item.id, i + 1]));
  rank.set("start", 0);
  rank.set("end", Number.MAX_SAFE_INTEGER);
  nodes.sort((a, b) => (rank.get(a.id) ?? 0) - (rank.get(b.id) ?? 0));
  edges.sort((a, b) => (rank.get(a.from) ?? 0) - (rank.get(b.from) ?? 0));
  return { version: 1, nodes, edges };
}

export function flatten(line: Line): LineItem[] {
  return line.flatMap((item) =>
    item.kind === "step"
      ? [item]
      : [item, ...item.lanes.flatMap((l) => flatten(l.items)), ...flatten(item.otherwise)],
  );
}

// ---------- Opérations (pures : rendent une nouvelle ligne) ----------
export type Place = { after: string } | { into: string; lane: number | "otherwise" } | { start: true };

const clone = (line: Line): Line => JSON.parse(JSON.stringify(line)) as Line;

export function newId(line: Line, base: string): string {
  const ids = new Set(flatten(line).map((i) => i.id));
  if (!ids.has(base)) return base;
  for (let n = 2; ; n += 1) if (!ids.has(`${base}-${n}`)) return `${base}-${n}`;
}

// Liste qui contient l'élément `id`, et sa position.
function locate(line: Line, id: string): { list: Line; index: number } | null {
  const i = line.findIndex((item) => item.id === id);
  if (i >= 0) return { list: line, index: i };
  for (const item of line) {
    if (item.kind !== "branch") continue;
    for (const list of [...item.lanes.map((l) => l.items), item.otherwise]) {
      const found = locate(list, id);
      if (found) return found;
    }
  }
  return null;
}

export function find(line: Line, id: string): LineItem | null {
  const at = locate(line, id);
  return at ? at.list[at.index] : null;
}

export function insert(line: Line, place: Place, item: LineItem): Line {
  const next = clone(line);
  if ("start" in place) {
    next.unshift(item);
    return next;
  }
  if ("after" in place) {
    const at = locate(next, place.after);
    if (!at) throw new Error(`unknown ${place.after}`);
    at.list.splice(at.index + 1, 0, item);
    return next;
  }
  const branch = find(next, place.into);
  if (!branch || branch.kind !== "branch") throw new Error(`not a branch ${place.into}`);
  (place.lane === "otherwise" ? branch.otherwise : branch.lanes[place.lane].items).unshift(item);
  return next;
}

export function remove(line: Line, id: string): Line {
  const next = clone(line);
  const at = locate(next, id);
  if (at) at.list.splice(at.index, 1);
  return next;
}

export function move(line: Line, id: string, delta: -1 | 1): Line {
  const next = clone(line);
  const at = locate(next, id);
  if (!at) return next;
  const to = at.index + delta;
  if (to < 0 || to >= at.list.length) return next;
  [at.list[at.index], at.list[to]] = [at.list[to], at.list[at.index]];
  return next;
}

export function canMove(line: Line, id: string, delta: -1 | 1): boolean {
  const at = locate(line, id);
  if (!at) return false;
  const to = at.index + delta;
  if (to < 0 || to >= at.list.length) return false;
  // Identité toujours en tête, récapitulatif toujours en dernier (garde-fous du validateur, en direct).
  const moving = at.list[at.index];
  const other = at.list[to];
  const pinned = (item: LineItem) =>
    item.kind === "step" && (item.step === "identity" || item.step === "summary");
  return !pinned(moving) && !pinned(other);
}

export function update(line: Line, id: string, change: (item: LineItem) => LineItem): Line {
  const next = clone(line);
  const at = locate(next, id);
  if (at) at.list[at.index] = change(at.list[at.index]);
  return next;
}

// ---------- Chemins, durées, différences ----------
export interface Persona {
  answers: Record<string, JourneyValue>;
  facts: Record<string, JourneyValue>;
}

function conditionKey(c: JourneyCondition): { source: "answers" | "facts"; key: string } {
  return c.source === "answer" ? { source: "answers", key: c.field } : { source: "facts", key: c.fact };
}

// Tous les chemins possibles : une combinaison par valeur de chaque aiguillage (plus « sinon »), dédoublonnés.
export function allPaths(
  document: JourneyDocument,
  base: Persona = { answers: {}, facts: {} },
): { persona: Persona; path: string[] }[] {
  const branches = document.nodes.filter(
    (n): n is Extract<JourneyNode, { kind: "branch" }> => n.kind === "branch",
  );
  const choices = new Map<
    string,
    { source: "answers" | "facts"; key: string; values: (JourneyValue | undefined)[] }
  >();
  for (const b of branches) {
    const { source, key } = conditionKey(b.condition);
    const entry = choices.get(`${source}:${key}`) ?? { source, key, values: [undefined] };
    for (const e of document.edges)
      if (e.from === b.id && e.when && !entry.values.includes(e.when.equals))
        entry.values.push(e.when.equals);
    choices.set(`${source}:${key}`, entry);
  }
  let personas: Persona[] = [{ answers: { ...base.answers }, facts: { ...base.facts } }];
  for (const { source, key, values } of choices.values()) {
    personas = personas.flatMap((p) =>
      values.map((v) => {
        const copy: Persona = { answers: { ...p.answers }, facts: { ...p.facts } };
        if (v === undefined) delete copy[source][key];
        else copy[source][key] = v;
        return copy;
      }),
    );
  }
  const seen = new Map<string, { persona: Persona; path: string[] }>();
  for (const persona of personas) {
    const path = pathFor(document, persona);
    const key = path.join(">");
    if (!seen.has(key)) seen.set(key, { persona, path });
  }
  return [...seen.values()];
}

export function seconds(path: readonly string[]): number {
  return path.reduce((sum, step) => sum + (STEP_SECONDS[step] ?? 30), 0);
}

export type DiffMark = "same" | "added" | "removed";
// Différence étape par étape entre deux chemins (plus longue sous-suite commune) : ce que le brouillon ajoute ou
// retire au chemin publié, pour le même visiteur.
export function diffPaths(
  published: readonly string[],
  draft: readonly string[],
): { step: string; mark: DiffMark }[] {
  const n = published.length;
  const m = draft.length;
  const lcs: number[][] = Array.from({ length: n + 1 }, () => Array<number>(m + 1).fill(0));
  for (let i = n - 1; i >= 0; i -= 1)
    for (let j = m - 1; j >= 0; j -= 1)
      lcs[i][j] = published[i] === draft[j] ? lcs[i + 1][j + 1] + 1 : Math.max(lcs[i + 1][j], lcs[i][j + 1]);
  const result: { step: string; mark: DiffMark }[] = [];
  let i = 0;
  let j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && published[i] === draft[j]) {
      result.push({ step: draft[j], mark: "same" });
      i += 1;
      j += 1;
    } else if (j < m && (i >= n || lcs[i][j + 1] >= lcs[i + 1][j])) {
      result.push({ step: draft[j], mark: "added" });
      j += 1;
    } else {
      result.push({ step: published[i], mark: "removed" });
      i += 1;
    }
  }
  return result;
}

// Une étape « Formulaire » n'a de sens que si le type a des champs personnalisés (le kiosque la saute sinon, E5).
export function paletteSteps(fields: readonly TypeField[], line: Line): string[] {
  const present = new Set(flatten(line).flatMap((i) => (i.kind === "step" ? [i.step] : [])));
  return STEPS.filter((s) => {
    if (s === "form" && !fields.length) return false;
    // Identité, hôte, récapitulatif : déjà sur la ligne (obligatoires, une seule fois).
    if (REQUIRED_STEPS.includes(s) && present.has(s)) return false;
    return true;
  });
}

// Champs qui peuvent porter un aiguillage : oui/non ou liste (Validator : field_kind).
export function branchableFields(fields: readonly TypeField[]): TypeField[] {
  return fields.filter((f) => f.kind === "boolean" || f.kind === "list");
}

export function firstValue(condition: JourneyCondition, fields: readonly TypeField[]): JourneyValue {
  if (condition.source === "fact") return condition.fact === "locale" ? "fr" : true;
  const field = fields.find((f) => f.key === condition.field);
  return field?.kind === "list" ? (field.options[0]?.value ?? "") : true;
}
