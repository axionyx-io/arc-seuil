// Comparaison de deux versions d'un texte riche (règlements : geste réel du 02/12, M1 ; regeste 20h04, N2). Tout ce qui
// change l'empreinte signée doit apparaître, MISE EN FORME COMPRISE : bloc par bloc (nature, niveau, alignement,
// retrait), puis mot à mot, chaque mot avec sa mise en forme (gras, italique, souligné, barré, lien, couleur,
// surlignage, taille, police). Rendu par le composant appelant (aucun HTML construit ici).
import type { RichDoc } from "./schema";

type Node = {
  type?: string;
  text?: string;
  attrs?: Record<string, unknown>;
  marks?: { type: string; attrs?: Record<string, unknown> }[];
  content?: Node[];
};
// Mise en forme d'un mot : liste triée de « type » ou « type:valeur » (bold, italic, link:https://…, color:red-700…).
export type Part = { op: "eq" | "add" | "del"; text: string; marks: string[] };
// Changement de mise en forme seule d'un passage : texte, avant, après.
export type FormatChange = { text: string; before: string[]; after: string[] };
export type Row = {
  op: "eq" | "add" | "del" | "mod";
  kind: string;
  parts: Part[];
  // Mise en forme du bloc (alignement, retrait…) avant → après, si elle change.
  block?: { before: string[]; after: string[] };
  formats?: FormatChange[];
};
type Token = { text: string; marks: string[] };
type Block = { kind: string; attrs: string[]; tokens: Token[] };

function markList(node: Node): string[] {
  return (node.marks ?? [])
    .flatMap((m) => {
      if (m.type === "link") return [`link:${String(m.attrs?.href ?? "")}`];
      if (m.type === "textStyle")
        return Object.entries(m.attrs ?? {})
          .filter(([, v]) => v !== null && v !== undefined && v !== "")
          .map(([k, v]) => `${k}:${String(v)}`);
      if (m.type === "highlight") return [`highlight:${String(m.attrs?.color ?? "")}`];
      return [m.type];
    })
    .sort();
}

// Libellé d'une pastille de donnée (geste du 03/12 : « Comparer » montrait la clé brute [tenant.name]) : le même que
// la pastille de l'éditeur ; la marque « variable » lui donne l'apparence de la pastille (rt-var rt-var-chip).
export type VariableLabel = (key: string) => string;
const keyLabel: VariableLabel = (key) => key;

function inlineTokens(node: Node, out: Token[], label: VariableLabel) {
  if (node.type === "text") {
    const marks = markList(node);
    for (const piece of (node.text ?? "").split(/(\s+)/).filter(Boolean)) out.push({ text: piece, marks });
    return;
  }
  if (node.type === "variable") {
    out.push({ text: label(String(node.attrs?.key ?? "")), marks: [...markList(node), "variable"] });
    return;
  }
  if (node.type === "hardBreak") {
    out.push({ text: " ", marks: [] });
    return;
  }
  (node.content ?? []).forEach((c) => inlineTokens(c, out, label));
}

function blockAttrs(node: Node): string[] {
  return Object.entries(node.attrs ?? {})
    .filter(([k, v]) => k !== "level" && v !== null && v !== undefined && v !== "" && v !== 0)
    .map(([k, v]) => `${k}:${String(v)}`)
    .sort();
}

// Blocs lisibles dans l'ordre du document.
export function blockList(doc: RichDoc | null | undefined, label: VariableLabel = keyLabel): Block[] {
  const out: Block[] = [];
  const push = (kind: string, node: Node, prefix: Token[]) => {
    const tokens = [...prefix];
    inlineTokens(node, tokens, label);
    out.push({ kind, attrs: blockAttrs(node), tokens });
  };
  const walk = (node: Node, prefix: Token[]) => {
    switch (node.type) {
      case "paragraph":
        push("p", node, prefix);
        return;
      case "heading":
        push(`h${String(node.attrs?.level ?? 1)}`, node, []);
        return;
      case "bulletList":
      case "orderedList":
        (node.content ?? []).forEach((item, i) =>
          (item.content ?? []).forEach((child, j) => {
            const marker = node.type === "orderedList" ? `${i + 1}. ` : "• ";
            const indent = prefix.map(() => ({ text: "  ", marks: [] as string[] }));
            walk(
              child,
              j === 0 ? [...indent, { text: marker, marks: [] }] : [...indent, { text: "  ", marks: [] }],
            );
          }),
        );
        return;
      case "tableRow": {
        const tokens: Token[] = [];
        (node.content ?? []).forEach((cell, i) => {
          if (i) tokens.push({ text: " | ", marks: [] });
          inlineTokens(cell, tokens, label);
        });
        out.push({ kind: "tr", attrs: [], tokens });
        return;
      }
      case "image":
        out.push({
          kind: "img",
          attrs: blockAttrs({ attrs: { ...node.attrs, alt: undefined } }),
          tokens: [{ text: `[image${node.attrs?.alt ? ` : ${String(node.attrs.alt)}` : ""}]`, marks: [] }],
        });
        return;
      case "horizontalRule":
      case "pageBreak":
        out.push({ kind: node.type, attrs: [], tokens: [{ text: "———", marks: [] }] });
        return;
      case "smartBlock":
        out.push({
          kind: "block",
          attrs: [],
          tokens: [{ text: `[${String(node.attrs?.kind ?? "")}]`, marks: [] }],
        });
        return;
      default:
        (node.content ?? []).forEach((c) => walk(c, prefix));
    }
  };
  if (doc) walk(doc as Node, []);
  return out.filter((b) => b.tokens.some((t) => t.text.trim() !== "") || b.kind === "img");
}

// Texte seul des blocs (compatibilité, tests) : [nature, texte].
export function blocks(doc: RichDoc | null | undefined): [string, string][] {
  return blockList(doc).map((b) => [b.kind, b.tokens.map((t) => t.text).join("")]);
}

// Plus longue sous-suite commune (O(n·m), textes de règlement : quelques centaines de blocs ou de mots au plus).
function lcs<T>(a: T[], b: T[], same: (x: T, y: T) => boolean): ["eq" | "add" | "del", number, number][] {
  const n = a.length;
  const m = b.length;
  const table = Array.from({ length: n + 1 }, () => new Array<number>(m + 1).fill(0));
  for (let i = n - 1; i >= 0; i--)
    for (let j = m - 1; j >= 0; j--)
      table[i]![j] = same(a[i]!, b[j]!)
        ? table[i + 1]![j + 1]! + 1
        : Math.max(table[i + 1]![j]!, table[i]![j + 1]!);
  const ops: ["eq" | "add" | "del", number, number][] = [];
  let i = 0;
  let j = 0;
  while (i < n && j < m) {
    if (same(a[i]!, b[j]!)) ops.push(["eq", i++, j++]);
    else if (table[i + 1]![j]! >= table[i]![j + 1]!) ops.push(["del", i++, -1]);
    else ops.push(["add", -1, j++]);
  }
  while (i < n) ops.push(["del", i++, -1]);
  while (j < m) ops.push(["add", -1, j++]);
  return ops;
}

const key = (t: Token) => `${t.text}\u0000${t.marks.join(",")}`;
const sameMarks = (a: string[], b: string[]) => a.join(",") === b.join(",");

function diffTokens(a: Token[], b: Token[]): Part[] {
  const parts: Part[] = [];
  for (const [op, i, j] of lcs(a, b, (x, y) => key(x) === key(y))) {
    const token = op === "add" ? b[j]! : a[i]!;
    const last = parts[parts.length - 1];
    if (last && last.op === op && sameMarks(last.marks, token.marks)) last.text += token.text;
    else parts.push({ op, text: token.text, marks: token.marks });
  }
  return parts;
}

// Passages dont SEUL le format change (même texte retiré puis ajouté) : listés pour être dits en clair.
function formatChanges(parts: Part[]): FormatChange[] {
  const changes: FormatChange[] = [];
  for (let k = 0; k < parts.length; k++) {
    const del = parts[k]!;
    if (del.op !== "del" || !del.text.trim()) continue;
    const add = parts.slice(k + 1).find((p) => p.op === "add" && p.text.trim() === del.text.trim());
    if (add && !sameMarks(add.marks, del.marks))
      changes.push({ text: del.text.trim(), before: del.marks, after: add.marks });
  }
  return changes;
}

export function diffWords(before: string, after: string): Part[] {
  const tok = (s: string) =>
    s
      .split(/(\s+)/)
      .filter(Boolean)
      .map((text) => ({ text, marks: [] as string[] }));
  return diffTokens(tok(before), tok(after));
}

const textOf = (b: Block) => b.tokens.map((t) => t.text).join("");
const blockKey = (b: Block) => `${b.kind}|${b.attrs.join(",")}|${b.tokens.map(key).join("\u0001")}`;

// Deux blocs se rapprochent (« modifié ») s'ils sont de même nature et partagent au moins la moitié de leurs mots ; sinon
// l'un est retiré et l'autre ajouté.
function similar(a: Block, b: Block): boolean {
  if (a.kind !== b.kind) return false;
  const words = (bl: Block) => textOf(bl).toLowerCase().split(/\s+/).filter(Boolean);
  const wa = words(a);
  const wb = new Set(words(b));
  const common = wa.filter((w) => wb.has(w)).length;
  return common * 2 >= Math.max(wa.length, wb.size, 1);
}

// Lignes de comparaison : bloc inchangé, ajouté, retiré, ou modifié (texte, mise en forme des mots ou du bloc). Entre
// deux blocs inchangés, chaque bloc retiré est rapproché du premier bloc ajouté semblable, dans l'ordre.
export function diffDocs(
  before: RichDoc | null | undefined,
  after: RichDoc | null | undefined,
  label: VariableLabel = keyLabel,
): Row[] {
  const a = blockList(before, label);
  const b = blockList(after, label);
  const rows: Row[] = [];
  let dels: number[] = [];
  let adds: number[] = [];
  const whole = (block: Block, op: "eq" | "add" | "del"): Part[] =>
    diffTokens(block.tokens, block.tokens).map((p) => ({ ...p, op }));
  const flush = () => {
    const used = new Set<number>();
    const pairs = new Map<number, number>();
    for (const i of dels) {
      const j = adds.find((x) => !used.has(x) && similar(a[i]!, b[x]!));
      if (j !== undefined) {
        used.add(j);
        pairs.set(i, j);
      }
    }
    for (const i of dels) {
      const j = pairs.get(i);
      if (j === undefined) continue;
      const parts = diffTokens(a[i]!.tokens, b[j]!.tokens);
      const row: Row = { op: "mod", kind: b[j]!.kind, parts, formats: formatChanges(parts) };
      if (a[i]!.attrs.join(",") !== b[j]!.attrs.join(","))
        row.block = { before: a[i]!.attrs, after: b[j]!.attrs };
      rows.push(row);
    }
    for (const i of dels)
      if (!pairs.has(i)) rows.push({ op: "del", kind: a[i]!.kind, parts: whole(a[i]!, "del") });
    for (const j of adds)
      if (!used.has(j)) rows.push({ op: "add", kind: b[j]!.kind, parts: whole(b[j]!, "add") });
    dels = [];
    adds = [];
  };
  for (const [op, i, j] of lcs(a, b, (x, y) => blockKey(x) === blockKey(y))) {
    if (op === "eq") {
      flush();
      rows.push({ op: "eq", kind: a[i]!.kind, parts: whole(a[i]!, "eq") });
    } else if (op === "del") dels.push(i);
    else adds.push(j);
  }
  flush();
  return rows;
}
