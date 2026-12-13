// Extensions Tiptap du contenu riche (ADR-0030 §6). Règle d'or : AUCUNE n'écrit d'attribut `style` (CSP
// `style-src 'self'`) ; chaque valeur fermée du schéma devient une classe de rich_text.css, la même que celle du rendu
// serveur (RichText::HtmlRenderer). Les noms de nœuds et d'attributs sont ceux que valide RichText::Document.
import { Extension, Mark, Node, mergeAttributes } from "@tiptap/core";
import StarterKit from "@tiptap/starter-kit";
import { Table, TableCell, TableHeader, TableRow } from "@tiptap/extension-table";
import { Placeholder } from "@tiptap/extensions";
import type { Extensions } from "@tiptap/core";
import { NodeSelection, Plugin, PluginKey, TextSelection } from "@tiptap/pm/state";
import type { Node as PMNode } from "@tiptap/pm/model";
import { richTextSchema, type Profile } from "./schema";

declare module "@tiptap/core" {
  interface Commands<ReturnType> {
    seuilStyle: {
      setStyle: (attrs: { color?: string | null; font?: string | null; size?: string | null }) => ReturnType;
      setHighlightColor: (color: string | null) => ReturnType;
      setAlign: (align: string) => ReturnType;
      indent: () => ReturnType;
      outdent: () => ReturnType;
      insertVariable: (key: string) => ReturnType;
      insertSmartBlock: (kind: string) => ReturnType;
      insertPageBreak: () => ReturnType;
      insertRichImage: (attrs: { asset: string; sha256: string; alt?: string; url: string }) => ReturnType;
    };
  }
}

const classValue = (prefix: string, values: Record<string, unknown> | unknown[]) => ({
  parseHTML: (element: HTMLElement) => {
    const keys = Array.isArray(values) ? values.map(String) : Object.keys(values);
    const hit = Array.from(element.classList).find(
      (c) => c.startsWith(prefix) && keys.includes(c.slice(prefix.length)),
    );
    return hit ? hit.slice(prefix.length) : null;
  },
});

// Couleur, police et taille : une seule marque `textStyle` (comme le schéma), rendue en classes.
export const SeuilTextStyle = Mark.create<{ allowed: string[] }>({
  name: "textStyle",
  priority: 101,
  addOptions() {
    return { allowed: ["color", "font", "size"] };
  },
  // Un attribut que le profil ne permet pas n'est pas déclaré : ProseMirror l'écarte au collage comme au chargement.
  addAttributes() {
    const all = {
      color: { default: null, ...classValue("rt-c-", richTextSchema.colors) },
      font: { default: null, ...classValue("rt-f-", richTextSchema.fonts) },
      size: { default: null, ...classValue("rt-s-", richTextSchema.sizes) },
    };
    return Object.fromEntries(Object.entries(all).filter(([name]) => this.options.allowed.includes(name)));
  },
  parseHTML() {
    return [
      { tag: "span", getAttrs: (el) => ((el as HTMLElement).className.match(/\brt-[cfs]-/) ? {} : false) },
    ];
  },
  renderHTML({ HTMLAttributes }) {
    const { color, font, size } = HTMLAttributes as Record<string, string | null>;
    const classes = [color && `rt-c-${color}`, font && `rt-f-${font}`, size && `rt-s-${size}`]
      .filter(Boolean)
      .join(" ");
    return ["span", { class: classes }, 0];
  },
  addCommands() {
    return {
      setStyle:
        (attrs) =>
        ({ chain, editor }) => {
          const next = { ...editor.getAttributes("textStyle"), ...attrs };
          const empty = !next.color && !next.font && !next.size;
          return empty ? chain().unsetMark("textStyle").run() : chain().setMark("textStyle", next).run();
        },
    };
  },
});

export const SeuilHighlight = Mark.create({
  name: "highlight",
  addAttributes() {
    return { color: { default: "yellow", ...classValue("rt-hl-", richTextSchema.highlights) } };
  },
  parseHTML() {
    return [{ tag: "mark" }];
  },
  renderHTML({ HTMLAttributes }) {
    return ["mark", { class: `rt-hl-${HTMLAttributes.color ?? "yellow"}` }, 0];
  },
  addCommands() {
    return {
      setHighlightColor:
        (color) =>
        ({ commands }) =>
          color ? commands.setMark("highlight", { color }) : commands.unsetMark("highlight"),
    };
  },
});

// Alignement et retrait des paragraphes et titres, en classes.
export const SeuilBlockAttributes = Extension.create({
  name: "seuilBlockAttributes",
  addGlobalAttributes() {
    return [
      {
        types: ["paragraph", "heading"],
        attributes: {
          textAlign: {
            default: null,
            ...classValue("rt-al-", richTextSchema.align),
            renderHTML: (attrs) => (attrs.textAlign ? { class: `rt-al-${attrs.textAlign}` } : {}),
          },
        },
      },
      {
        types: ["paragraph"],
        attributes: {
          indent: {
            default: null,
            parseHTML: (el: HTMLElement) => {
              const hit = Array.from(el.classList).find((c) => /^rt-in-[1-4]$/.test(c));
              return hit ? Number(hit.slice(6)) : null;
            },
            renderHTML: (attrs) => (attrs.indent ? { class: `rt-in-${attrs.indent}` } : {}),
          },
        },
      },
    ];
  },
  addCommands() {
    const step =
      (delta: number) =>
      ({
        tr,
        state,
        dispatch,
      }: {
        tr: import("@tiptap/pm/state").Transaction;
        state: import("@tiptap/pm/state").EditorState;
        dispatch?: unknown;
      }) => {
        let changed = false;
        state.doc.nodesBetween(state.selection.from, state.selection.to, (node, pos) => {
          if (node.type.name !== "paragraph") return;
          const value = Math.max(0, Math.min(4, Number(node.attrs.indent ?? 0) + delta));
          tr.setNodeMarkup(pos, undefined, { ...node.attrs, indent: value || null });
          changed = true;
        });
        if (changed && dispatch) (dispatch as (t: typeof tr) => void)(tr);
        return changed;
      };
    return {
      setAlign:
        (align) =>
        ({ commands }) =>
          ["paragraph", "heading"]
            .map((t) => commands.updateAttributes(t, { textAlign: align === "left" ? null : align }))
            .some(Boolean),
      indent: () => step(1),
      outdent: () => step(-1),
    };
  },
  addKeyboardShortcuts() {
    return {
      "Mod-Shift-l": () => this.editor.commands.setAlign("left"),
      "Mod-Shift-e": () => this.editor.commands.setAlign("center"),
      "Mod-Shift-r": () => this.editor.commands.setAlign("right"),
      "Mod-Shift-j": () => this.editor.commands.setAlign("justify"),
    };
  },
});

// Donnée insérable (pastille). Le libellé visible vient de l'éditeur (i18n), jamais du document.
export const Variable = Node.create<{ label: (key: string) => string }>({
  name: "variable",
  group: "inline",
  inline: true,
  atom: true,
  selectable: true,
  addOptions() {
    return { label: (key: string) => key };
  },
  addAttributes() {
    return { key: { default: null, parseHTML: (el) => el.getAttribute("data-variable") } };
  },
  parseHTML() {
    return [{ tag: "span[data-variable]" }];
  },
  renderHTML({ node }) {
    return [
      "span",
      { class: "rt-var rt-var-chip", "data-variable": node.attrs.key, contenteditable: "false" },
      this.options.label(node.attrs.key),
    ];
  },
  renderText({ node }) {
    return `{{${node.attrs.key}}}`;
  },
  addCommands() {
    return {
      insertVariable:
        (key) =>
        ({ commands }) =>
          commands.insertContent({ type: "variable", attrs: { key } }),
    };
  },
});

// Bloc intelligent d'e-mail (QR d'arrivée, détails du rendez-vous…) : déplaçable, pas modifiable.
export const SmartBlock = Node.create<{ label: (kind: string) => string }>({
  name: "smartBlock",
  group: "block",
  atom: true,
  draggable: true,
  addOptions() {
    return { label: (kind: string) => kind };
  },
  addAttributes() {
    return { kind: { default: null, parseHTML: (el) => el.getAttribute("data-smart-block") } };
  },
  parseHTML() {
    return [{ tag: "div[data-smart-block]" }];
  },
  renderHTML({ node }) {
    return [
      "div",
      { class: "rt-smart-block", "data-smart-block": node.attrs.kind, contenteditable: "false" },
      this.options.label(node.attrs.kind),
    ];
  },
  addCommands() {
    return {
      insertSmartBlock:
        (kind) =>
        ({ commands }) =>
          commands.insertContent({ type: "smartBlock", attrs: { kind } }),
    };
  },
  // Un bloc obligatoire (QR, détails du rendez-vous, message d'alerte…) ne disparaît jamais par l'éditeur : frappe sur
  // le bloc sélectionné, Retour arrière, coupe, collage par-dessus. Le déplacer (glisser) garde son compte : permis.
  addProseMirrorPlugins() {
    return [
      new Plugin({
        key: new PluginKey("seuilSmartBlockLock"),
        filterTransaction: (tr, state) => {
          if (!tr.docChanged) return true;
          const before = countSmartBlocks(state.doc);
          const after = countSmartBlocks(tr.doc);
          return Object.entries(before).every(([kind, n]) => (after[kind] ?? 0) >= n);
        },
      }),
    ];
  },
});

export function countSmartBlocks(doc: PMNode): Record<string, number> {
  const counts: Record<string, number> = {};
  doc.descendants((node) => {
    if (node.type.name === "smartBlock")
      counts[node.attrs.kind as string] = (counts[node.attrs.kind as string] ?? 0) + 1;
  });
  return counts;
}

export const PageBreak = Node.create({
  name: "pageBreak",
  group: "block",
  atom: true,
  parseHTML() {
    return [{ tag: "hr.rt-page-break", priority: 60 }]; // avant la règle « hr » du trait (collage interne)
  },
  renderHTML() {
    return ["hr", { class: "rt-page-break" }];
  },
  addCommands() {
    return {
      insertPageBreak:
        () =>
        ({ commands }) =>
          commands.insertContent({ type: "pageBreak" }),
    };
  },
});

// Image d'un contenu riche : référence `asset` (public_id) + `sha256` ; l'URL d'affichage n'existe que dans l'éditeur
// (route authentifiée du back-office) et n'est jamais enregistrée. Revue de e8f3d51d (c5) : seul un identifiant UUID et
// une empreinte SHA-256 sont acceptés, sinon une figure collée forgée ferait partir un GET de même origine vers une
// adresse choisie (avec la session de l'administrateur).
const ASSET_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SHA256 = /^[0-9a-f]{64}$/i;
export function assetUrl(asset: unknown): string {
  return typeof asset === "string" && ASSET_ID.test(asset) ? `/app/admin/rich_text/assets/${asset}` : "";
}
export const RichImage = Node.create<{ url: (asset: string) => string }>({
  name: "image",
  group: "block",
  atom: true,
  draggable: true,
  addOptions() {
    return { url: assetUrl };
  },
  addAttributes() {
    return {
      asset: { default: null },
      sha256: { default: null },
      alt: { default: "" },
      width: { default: 100 },
      align: { default: "center" },
    };
  },
  parseHTML() {
    return [
      {
        tag: "figure[data-asset]",
        getAttrs: (el) => {
          const e = el as HTMLElement;
          if (!ASSET_ID.test(e.dataset.asset ?? "") || !SHA256.test(e.dataset.sha256 ?? "")) return false;
          return {
            asset: e.dataset.asset,
            sha256: e.dataset.sha256,
            alt: e.querySelector("img")?.getAttribute("alt") ?? "",
          };
        },
      },
    ];
  },
  renderHTML({ node }) {
    const { asset, sha256, alt, width, align } = node.attrs;
    return [
      "figure",
      mergeAttributes({
        class: `rt-img rt-w-${width} rt-img-${align}`,
        "data-asset": asset,
        "data-sha256": sha256,
      }),
      ["img", { src: this.options.url(asset), alt: alt ?? "" }],
    ];
  },
  addCommands() {
    return {
      insertRichImage:
        ({ asset, sha256, alt }) =>
        ({ state, tr, commands }) => {
          const image = { type: "image", attrs: { asset, sha256, alt: alt ?? "" } };
          // Une image sélectionnée (cliquée pour la régler) n'est jamais remplacée en silence par la suivante : la nouvelle
          // va juste après (contrôle du code de d3eb7b8e, l3).
          const { selection } = state;
          const inserted =
            selection instanceof NodeSelection && selection.node.type.name === "image"
              ? commands.insertContentAt(selection.to, image)
              : commands.insertContent(image);
          if (!inserted) return false;
          // Puis le curseur APRÈS l'image insérée, jamais l'image laissée sélectionnée : la frappe ou un tableau inséré
          // aussitôt la remplacerait (l5, Axionyx 03h35). Sans paragraphe derrière, on en crée un.
          if (tr.selection instanceof NodeSelection && tr.selection.node.type.name === "image") {
            const after = tr.selection.to;
            if (!tr.doc.resolve(after).nodeAfter?.isTextblock) {
              tr.insert(after, state.schema.nodes.paragraph.create());
            }
            tr.setSelection(TextSelection.create(tr.doc, after + 1));
          }
          return true;
        },
    };
  },
});

// Tableau sans redimensionnement ni largeur en style (prosemirror-tables écrirait `style="width:…"`).
export const SeuilTable = Table.extend({
  renderHTML({ HTMLAttributes }) {
    const rest = { ...(HTMLAttributes as Record<string, unknown>) };
    delete rest.style;
    return ["table", mergeAttributes(rest), ["tbody", 0]];
  },
}).configure({ resizable: false });

const cellAttrs = {
  addAttributes() {
    return {
      colspan: { default: 1 },
      rowspan: { default: 1 },
    };
  },
};
export const SeuilTableCell = TableCell.extend(cellAttrs);
export const SeuilTableHeader = TableHeader.extend(cellAttrs);

export interface ExtensionOptions {
  profile: Profile;
  placeholder?: string;
  variableLabel: (key: string) => string;
  smartBlockLabel: (kind: string) => string;
  assetUrl?: (asset: string) => string;
}

export function seuilExtensions(options: ExtensionOptions): Extensions {
  const p = richTextSchema.profiles[options.profile];
  const has = (t: string) => p.blocks.includes(t) || p.marks.includes(t) || p.inline.includes(t);
  const list: Extensions = [
    StarterKit.configure({
      code: false,
      codeBlock: false,
      heading: has("heading") ? { levels: [1, 2, 3] } : false,
      bulletList: has("bulletList") ? {} : false,
      orderedList: has("orderedList") ? {} : false,
      listItem: has("bulletList") || has("orderedList") ? {} : false,
      listKeymap: has("bulletList") || has("orderedList") ? {} : false,
      blockquote: has("blockquote") ? {} : false,
      horizontalRule: has("horizontalRule") ? {} : false,
      strike: has("strike") ? {} : false,
      link: {
        openOnClick: false,
        // Tranché par Axionyx (02/12 19h57, M5) : une adresse ÉCRITE EN ENTIER (https://…, mailto:…) devient un lien, à la
        // frappe comme au collage, puisque la cible est le texte visible ; un mot nu (« rapport.zip », « site.name »,
        // « example.com ») jamais. Le bouton Lien (Ctrl+K) reste la voie pour un libellé.
        autolink: true,
        linkOnPaste: false,
        shouldAutoLink: (url: string) => /^(https?:\/\/|mailto:)/i.test(url),
        // Pas d'option `protocols` : elle enregistre « mailto » comme protocole à « // » auprès de linkifyjs, et
        // « mailto:accueil@acme.example » n'était plus reconnu (regeste de e8f3d51d). Les adresses permises restent
        // celles du serveur (RichText::Document) : http, https, mailto.
        isAllowedUri: (url: string) => /^(https?:\/\/|mailto:)/i.test(url),
        HTMLAttributes: { rel: "noopener noreferrer", target: null },
      },
      trailingNode: false,
    }),
    SeuilTextStyle.configure({ allowed: p.text_style ?? ["color", "font", "size"] }),
    Variable.configure({ label: options.variableLabel }),
    Placeholder.configure({ placeholder: options.placeholder ?? "" }),
  ];
  if (has("highlight")) list.push(SeuilHighlight);
  if (p.block_attrs !== false) list.push(SeuilBlockAttributes);
  if (has("table")) list.push(SeuilTable, TableRow, SeuilTableHeader, SeuilTableCell);
  if (has("image")) list.push(RichImage.configure(options.assetUrl ? { url: options.assetUrl } : {}));
  if (has("pageBreak")) list.push(PageBreak);
  if (has("smartBlock")) list.push(SmartBlock.configure({ label: options.smartBlockLabel }));
  return list;
}
