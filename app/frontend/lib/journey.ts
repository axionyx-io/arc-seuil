// Parcours du kiosque en graphe versionné (V2 point 14) : même document et même sémantique que Journey::Path côté
// serveur, prouvés par les mêmes épreuves (spec/fixtures/journeys). Une réponse absente ne prend aucune voie
// conditionnelle : on suit le « sinon » (même règle que lib/flowRules.ts).
export type JourneyValue = string | boolean;

export type JourneyCondition = { source: "answer"; field: string } | { source: "fact"; fact: string };

export type JourneyNode =
  | { id: string; kind: "start" | "end" }
  | { id: string; kind: "step"; step: string; settings?: Record<string, unknown> }
  | { id: string; kind: "branch"; condition: JourneyCondition };

export interface JourneyEdge {
  from: string;
  to: string;
  when?: { equals: JourneyValue };
}

export interface JourneyDocument {
  version: 1;
  nodes: JourneyNode[];
  edges: JourneyEdge[];
}

export interface JourneyContext {
  answers?: Readonly<Record<string, unknown>>;
  facts?: Readonly<Record<string, unknown>>;
}

export class InvalidJourney extends Error {
  constructor(message: string) {
    super(`journey: ${message}`);
    this.name = "InvalidJourney";
  }
}

function nextId(node: JourneyNode, edges: readonly JourneyEdge[], context: JourneyContext): string {
  let edge: JourneyEdge | undefined;
  if (node.kind === "branch") {
    const known = (node.condition.source === "answer" ? context.answers : context.facts) ?? {};
    const key = node.condition.source === "answer" ? node.condition.field : node.condition.fact;
    edge =
      edges.find(
        (e) =>
          e.when !== undefined &&
          Object.prototype.hasOwnProperty.call(known, key) &&
          known[key] === e.when.equals,
      ) ?? edges.find((e) => e.when === undefined);
  } else {
    edge = edges[0];
  }
  if (!edge) throw new InvalidJourney(`dead end at ${node.id}`);
  return edge.to;
}

// Document v1 bien formé au sens de l'évaluateur (même contrôle que Journey.well_formed? côté serveur) : tableaux de
// nœuds (objets à id texte) et d'arêtes (objets). Sinon InvalidJourney, jamais une TypeError (m3).
function assertWellFormed(document: unknown): asserts document is JourneyDocument {
  const doc = document as { nodes?: unknown; edges?: unknown } | null;
  const isObject = (value: unknown) => typeof value === "object" && value !== null && !Array.isArray(value);
  if (
    !isObject(doc) ||
    !Array.isArray(doc!.nodes) ||
    !Array.isArray(doc!.edges) ||
    !doc!.nodes.every((node) => isObject(node) && typeof (node as { id?: unknown }).id === "string") ||
    !doc!.edges.every(isObject)
  ) {
    throw new InvalidJourney("malformed document");
  }
}

type StepNode = Extract<JourneyNode, { kind: "step" }>;

// Étapes jouées (les nœuds, réglages compris), dans l'ordre, pour ce contexte. Règlement dû (fait policy_due vrai,
// KIO-05) : si le chemin évite toute étape « policy », la première étape « policy » du document (ordre des nœuds) est
// remise juste avant le récapitulatif ; sans étape « policy » dans le document, rien. Même règle que Journey::Path.
export function stepsFor(document: JourneyDocument, context: JourneyContext): StepNode[] {
  assertWellFormed(document);
  const nodes = new Map(document.nodes.map((n) => [n.id, n]));
  const outgoing = new Map<string, JourneyEdge[]>();
  for (const edge of document.edges) outgoing.set(edge.from, [...(outgoing.get(edge.from) ?? []), edge]);
  const starts = document.nodes.filter((n) => n.kind === "start");
  if (starts.length !== 1) throw new InvalidJourney(`${starts.length} start nodes`);

  const steps: StepNode[] = [];
  let current = starts[0].id;
  for (let i = 0; i <= nodes.size; i += 1) {
    const node = nodes.get(current);
    if (!node) throw new InvalidJourney(`unknown node ${current}`);
    if (node.kind === "end") return withDuePolicy(document, steps, context);
    if (node.kind === "step") steps.push(node);
    current = nextId(node, outgoing.get(current) ?? [], context);
  }
  throw new InvalidJourney("no end reached");
}

function withDuePolicy(document: JourneyDocument, steps: StepNode[], context: JourneyContext): StepNode[] {
  if (context.facts?.policy_due !== true || steps.some((n) => n.step === "policy")) return steps;
  const policy = document.nodes.find((n): n is StepNode => n.kind === "step" && n.step === "policy");
  if (!policy) return steps;
  let at = steps.length;
  for (let i = steps.length - 1; i >= 0; i -= 1) {
    if (steps[i].step === "summary") {
      at = i;
      break;
    }
  }
  return [...steps.slice(0, at), policy, ...steps.slice(at)];
}

// Étapes jouées, dans l'ordre, pour ce contexte.
export function pathFor(document: JourneyDocument, context: JourneyContext): string[] {
  return stepsFor(document, context).map((n) => n.step);
}

// Parcours en liste (flow) et règles « sauter l'écran si le champ vaut » (ADM-14) repris en document v1, nœud pour
// nœud comme Journey::Legacy.document_for côté serveur (épreuves legacy_*.json) : repli de la tablette quand le
// serveur ne sert pas encore `journey` (E5, un lot).
export function legacyJourney(
  flow: readonly string[],
  rules: readonly { skip: string; field: string; equals: JourneyValue }[],
): JourneyDocument {
  const kept = rules.filter((rule) => flow.includes(rule.skip)).map((rule, index) => ({ rule, index }));
  const branches = new Map(flow.map((screen) => [screen, kept.filter(({ rule }) => rule.skip === screen)]));
  const entry = (index: number): string => {
    if (index >= flow.length) return "end";
    const first = branches.get(flow[index])![0];
    return first ? `rule_${first.index + 1}` : flow[index];
  };
  const nodes: JourneyNode[] = [{ id: "start", kind: "start" }];
  const edges: JourneyEdge[] = [{ from: "start", to: entry(0) }];
  flow.forEach((screen, index) => {
    const chain = branches.get(screen)!;
    chain.forEach(({ rule, index: number }, position) => {
      const id = `rule_${number + 1}`;
      nodes.push({ id, kind: "branch", condition: { source: "answer", field: rule.field } });
      edges.push({ from: id, to: entry(index + 1), when: { equals: rule.equals } });
      const next = chain[position + 1];
      edges.push({ from: id, to: next ? `rule_${next.index + 1}` : screen });
    });
    nodes.push({ id: screen, kind: "step", step: screen });
    edges.push({ from: screen, to: entry(index + 1) });
  });
  nodes.push({ id: "end", kind: "end" });
  return { version: 1, nodes, edges };
}
