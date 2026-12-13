// Collage depuis Word, Outlook ou une page web (V2 point 15 ; geste réel du 02/12 19h02, B1 et M4) : on garde la
// STRUCTURE et la mise en forme permise, ramenée au schéma fermé (classes, jamais de style en ligne), et on dit ce qui
// change. Repris de la maquette du lot 3 (cleanPaste, contrôlée par Axionyx), adapté au schéma SeuilDoc :
// - listes Word (MsoListParagraph, mso-list:lN levelK) → vraies listes à puces ou numérotées, imbriquées ; le caractère
//   de puce et ses blancs (span mso-list:Ignore) disparaissent ;
// - alignement (centré, droite, justifié) → rt-al-* ; couleur → teinte la plus proche de la palette lisible (rt-c-*),
//   noir et gris → couleur du texte ; surlignage → rt-hl-* ; taille → cran le plus proche (rt-s-*), très grand → titre ;
//   police → famille la plus proche (rt-f-*) ;
// - liens http, https, mailto seulement ; images retirées (insérer par « Image » : aucune image externe), comptées.
import { richTextSchema } from "./schema";

// Collage INTERNE (copié dans un éditeur Seuil, presse-papiers marqué data-pm-slice par ProseMirror lui-même) : gardé
// à l'identique (pastilles de données, couleurs, images, sauts de page) ; seul un contenu externe est nettoyé (contrôle
// du code de a9999f5e, bloquant). Un faux marqueur dans un contenu externe ne donne rien de plus : le schéma fermé de
// l'éditeur puis celui du serveur (RichText::Document.parse) restent juges.
export function isInternalPaste(html: string): boolean {
  return /\sdata-pm-slice=/.test(html);
}

// Images à téléverser au collage : seulement un presse-papiers d'IMAGES seules (capture d'écran, image copiée). Word et
// LibreOffice joignent une image de la sélection à leur HTML : le texte est alors gardé et l'image ignorée est dite par
// la note de collage (contrôle du code de a9999f5e, majeur 1).
export function pastedImageFiles(data: DataTransfer | null | undefined): File[] {
  if (!data) return [];
  const text = (data.getData("text/html") || data.getData("text/plain") || "").trim();
  if (text) return [];
  return Array.from(data.files ?? []).filter((f) => f.type.startsWith("image/"));
}

export interface PasteReport {
  numbering: number;
  lists: number;
  colors: number;
  sizes: number;
  fonts: number;
  images: number;
  links: number;
  layout: number;
  word: boolean;
}

type RGB = [number, number, number];
const NAMED: Record<string, RGB> = {
  black: [0, 0, 0],
  white: [255, 255, 255],
  red: [255, 0, 0],
  yellow: [255, 255, 0],
  blue: [0, 0, 255],
  green: [0, 128, 0],
  fuchsia: [255, 0, 255],
  magenta: [255, 0, 255],
  aqua: [0, 255, 255],
  cyan: [0, 255, 255],
  gray: [128, 128, 128],
  grey: [128, 128, 128],
  orange: [255, 165, 0],
  purple: [128, 0, 128],
  navy: [0, 0, 128],
  maroon: [128, 0, 0],
  olive: [128, 128, 0],
  teal: [0, 128, 128],
  silver: [192, 192, 192],
  lime: [0, 255, 0],
  windowtext: [0, 0, 0],
};

function hexToRgb(hex: string): RGB {
  let h = hex.replace("#", "");
  if (h.length === 3)
    h = h
      .split("")
      .map((x) => x + x)
      .join("");
  const n = parseInt(h, 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}
export function parseColor(value: string): RGB | null {
  const v = value
    .trim()
    .toLowerCase()
    .replace(/\s*!important$/, "");
  let m = /^#([0-9a-f]{3}|[0-9a-f]{6})$/.exec(v);
  if (m) return hexToRgb(m[1] ?? "");
  m = /^rgba?\(([^)]+)\)/.exec(v);
  if (m) {
    const p = (m[1] ?? "")
      .split(/[\s,/]+/)
      .filter(Boolean)
      .map(parseFloat);
    if (p.length > 3 && p[3] === 0) return null;
    return p.slice(0, 3).map((x) => Math.max(0, Math.min(255, Math.round(x)))) as RGB;
  }
  return NAMED[v] ?? null;
}
const lum = ([r, g, b]: RGB) => {
  const f = (x: number) => {
    const c = x / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
};
function hsl([r, g, b]: RGB): [number, number, number] {
  const [R, G, B] = [r / 255, g / 255, b / 255];
  const mx = Math.max(R, G, B);
  const mn = Math.min(R, G, B);
  const l = (mx + mn) / 2;
  const d = mx - mn;
  let h = 0;
  let s = 0;
  if (d) {
    s = d / (1 - Math.abs(2 * l - 1));
    h = mx === R ? ((G - B) / d) % 6 : mx === G ? (B - R) / d + 2 : (R - G) / d + 4;
    h = (h * 60 + 360) % 360;
  }
  return [h, s, l];
}
// Teinte la plus proche d'une palette (écart de teinte, puis de luminance) ; null = couleur par défaut.
function nearest(palette: Record<string, string>, color: RGB): string | null {
  const [h, s] = hsl(color);
  if (s < 0.25) return null;
  let best: string | null = null;
  let bestDistance = Infinity;
  for (const [name, hex] of Object.entries(palette)) {
    const pc = hexToRgb(hex);
    const [ph, ps] = hsl(pc);
    // Les gris teintés (gray-900 a une saturation de 0,39) ne sont jamais la « teinte la plus proche » d'une couleur
    // franche : un bleu marine de titre devenait gris-noir (geste 08/12, titres bleu foncé rendus noirs).
    if (ps < 0.25 || name.startsWith("gray")) continue;
    const dh = Math.min(Math.abs(ph - h), 360 - Math.abs(ph - h));
    const d = dh + Math.abs(lum(pc) - lum(color)) * 40;
    if (d < bestDistance) {
      bestDistance = d;
      best = name;
    }
  }
  return best;
}
function exact(palette: Record<string, string>, color: RGB): string | null {
  const hex = `#${color.map((x) => x.toString(16).padStart(2, "0")).join("")}`.toUpperCase();
  return Object.entries(palette).find(([, v]) => v.toUpperCase() === hex)?.[0] ?? null;
}
function mapColor(value: string, report: PasteReport): string | null {
  const c = parseColor(value);
  if (!c) return null;
  const hit = exact(richTextSchema.colors, c);
  if (hit) return hit;
  const contrast = 1.05 / (lum(c) + 0.05);
  const [, s] = hsl(c);
  if (s < 0.25) {
    if (contrast < 4.5) report.colors += 1; // gris trop clair : texte normal
    return null;
  }
  report.colors += 1;
  if (contrast < 4.5 && lum(c) > 0.4) return null; // trop clair sur blanc (jaune…) : texte normal
  return nearest(richTextSchema.colors, c);
}
// Teinte de la palette lisible pour une couleur quelconque (null = couleur du texte) : règle du collage, partagée avec
// l'import PDF (V2 point 16), qui produit ses classes sans passer par un attribut style (CSP).
export function paletteColor(value: string): string | null {
  const report = {
    numbering: 0,
    lists: 0,
    colors: 0,
    sizes: 0,
    fonts: 0,
    images: 0,
    links: 0,
    layout: 0,
    word: false,
  };
  return mapColor(value, report);
}
function mapHighlight(value: string, report: PasteReport): string | null {
  const c = parseColor(value);
  if (!c || (c[0] > 245 && c[1] > 245 && c[2] > 245)) return null; // fond blanc : rien
  const hit = exact(richTextSchema.highlights, c);
  if (hit) return hit;
  report.colors += 1;
  return nearest(richTextSchema.highlights, c) ?? "yellow";
}
const toPx = (v: string) => {
  const m = /^([\d.]+)\s*(pt|px|em|rem|%)?/.exec(v.trim());
  if (!m) return null;
  const n = Number(m[1]);
  const unit = (m[2] ?? "px") as "pt" | "px" | "em" | "rem" | "%";
  return { pt: n * (4 / 3), px: n, em: n * 16, rem: n * 16, "%": n * 0.16 }[unit];
};
function mapSize(px: number, report: PasteReport): string | null {
  const entries = Object.entries(richTextSchema.sizes);
  const [name, size] = entries.reduce((a, b) => (Math.abs(b[1] - px) < Math.abs(a[1] - px) ? b : a));
  if (Math.abs(size - px) > 0.6) report.sizes += 1;
  return size === 16 ? null : name; // 16 px = taille par défaut
}
function mapFont(family: string, report: PasteReport): string | null {
  const f = family.toLowerCase();
  const fonts = Object.keys(richTextSchema.fonts);
  let key = "sans";
  if (/narrow|condensed/.test(f)) key = "condensed";
  else if (/comic|nunito|rounded|quicksand|varela|chalk/.test(f)) key = "rounded";
  else if (/times|georgia|garamond|cambria|palatino|book antiqua|minion|source serif|(^|[^-])serif/.test(f))
    key = "serif";
  const known =
    key === "sans"
      ? /inter|calibri|arial|helvetica|aptos|segoe|verdana|tahoma|roboto|system-ui|sans-serif|symbol/.test(f)
      : /source serif|georgia|roboto condensed|arial narrow|nunito/.test(f);
  if (!known) report.fonts += 1;
  return key !== "sans" && fonts.includes(key) ? key : null;
}

// Attribut style mis de côté EN TEXTE avant toute lecture (voir neutralize) : relu ici, jamais par le navigateur.
const STYLE_ATTR = "data-rt-style";
function styleOf(el: Element): Record<string, string> {
  const out: Record<string, string> = {};
  (el.getAttribute(STYLE_ATTR) ?? "").split(";").forEach((decl) => {
    const i = decl.indexOf(":");
    if (i > 0) out[decl.slice(0, i).trim().toLowerCase()] = decl.slice(i + 1).trim();
  });
  return out;
}

const DROP =
  /^(SCRIPT|STYLE|META|LINK|TITLE|HEAD|IFRAME|FRAME|OBJECT|EMBED|SVG|CANVAS|VIDEO|AUDIO|FORM|INPUT|BUTTON|SELECT|TEXTAREA|NOSCRIPT|TEMPLATE|XML)$/;
const BLOCK = /^(P|DIV|H[1-6]|BLOCKQUOTE|PRE|CENTER|SECTION|ARTICLE|HEADER|FOOTER|ADDRESS)$/;

// Liste Word : niveau (1…) et nature (numérotée d'après le marqueur « 1. », « a) », « iv. »), ou null.
function wordList(el: Element): { level: number; ordered: boolean; decimal: boolean } | null {
  const style = styleOf(el);
  const cls = el.getAttribute("class") ?? "";
  if (style["mso-list"] === undefined && !/MsoListParagraph/i.test(cls)) return null;
  const level = /level(\d+)/i.exec(style["mso-list"] ?? "");
  const ignore = Array.from(el.querySelectorAll("span")).find((s) =>
    /ignore/i.test(styleOf(s)["mso-list"] ?? ""),
  );
  const marker = (ignore?.textContent ?? "").replace(/\s+/g, "");
  const ordered = /^(\(?[0-9]+|[a-z]|[ivxlc]+)[.)]/i.test(marker);
  return { level: level ? Number(level[1]) : 1, ordered, decimal: /^\(?[0-9]/.test(marker) };
}

// Dans chaque BALISE (jamais dans le texte) : gestionnaires on… retirés et style renommé en data-rt-style, AVANT la
// lecture. Chromium signale une violation CSP (« Applying inline style violates … style-src 'self' ») dès qu'il LIT un
// attribut style, même dans un <template> d'un document détaché (constaté le 08/12, spec rich_text_paste_csp_spec.rb) ;
// un data-* n'est jamais appliqué. La sortie reste reconstruite sur liste blanche : ce filtre n'est pas la protection.
const TAG = /<[a-zA-Z][^\s/>]*(?:[^>"']|"[^"]*"|'[^']*')*>/g;
export function neutralize(html: string): string {
  return html.replace(TAG, (tag) =>
    tag
      .replace(/\son[a-z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)/gi, "")
      .replace(/(\s)style(\s*=)/gi, `$1${STYLE_ATTR}$2`),
  );
}

export function cleanPaste(html: string): { html: string; report: PasteReport } {
  const report: PasteReport = {
    numbering: 0,
    lists: 0,
    colors: 0,
    sizes: 0,
    fonts: 0,
    images: 0,
    links: 0,
    layout: 0,
    word: /mso-|class="?Mso|urn:schemas-microsoft|<o:p/i.test(html),
  };
  // Lecture dans un <template> d'un document détaché : contenu inerte (aucune image chargée, aucun attribut on…
  // compilé, donc aucune violation CSP signalée), comme le lit ProseMirror lui-même.
  const template = document.implementation.createHTMLDocument("").createElement("template");
  // Attributs on… retirés AVANT la lecture : Chromium signale (et bloque) un gestionnaire en ligne dès la lecture, même
  // inerte. La sortie, elle, est reconstruite sur liste blanche : ce filtre n'est pas la protection, il évite le bruit.
  template.innerHTML = neutralize(html.replace(/^[\s\S]*?<body[^>]*>/i, "").replace(/<\/body>[\s\S]*$/i, ""));
  const source = { body: template.content };
  const doc = document.implementation.createHTMLDocument("");
  const out = doc.createElement("div");
  const make = (tag: string) => doc.createElement(tag);

  // Contenu en ligne : gras, italique, souligné, barré, lien, couleur, surlignage, taille, police.
  function inline(el: Element, parent: Element, ctx: { heading: boolean }): Element {
    const tag = el.tagName.toUpperCase();
    const style = styleOf(el);
    let container = parent;
    const wrap = (t: string, cls?: string) => {
      const node = make(t);
      if (cls) node.className = cls;
      container.appendChild(node);
      container = node;
    };
    if (tag === "A") {
      const href = (el.getAttribute("href") ?? "").trim();
      if (/^(https?:\/\/|mailto:)/i.test(href)) {
        const a = make("a");
        a.setAttribute("href", href);
        container.appendChild(a);
        container = a;
      } else if (href && !href.startsWith("#")) report.links += 1;
    }
    const weight = style["font-weight"] ?? "";
    if (
      (/^(B|STRONG)$/.test(tag) && !/normal|[1-4]00/.test(weight)) ||
      /^(bold|bolder|[6-9]00)$/.test(weight)
    )
      if (!ctx.heading) wrap("strong");
    if (/^(I|EM)$/.test(tag) || /italic|oblique/.test(style["font-style"] ?? "")) wrap("em");
    const deco = (style["text-decoration"] ?? "") + (style["text-decoration-line"] ?? "");
    if (tag === "U" || /underline/.test(deco)) wrap("u");
    if (/^(S|STRIKE|DEL)$/.test(tag) || /line-through/.test(deco)) wrap("s");
    const background = style["background"] ?? style["background-color"] ?? style["mso-highlight"];
    if (background && !/url\(/i.test(background)) {
      const hl = mapHighlight(background.split(/\s+/)[0] ?? "", report);
      if (hl) wrap("mark", `rt-hl-${hl}`);
    }
    if (/url\(/i.test((style["background"] ?? "") + (style["background-image"] ?? ""))) report.images += 1;
    const classes: string[] = [];
    const color = style.color ?? (tag === "FONT" ? el.getAttribute("color") : null);
    if (color) {
      const c = mapColor(color, report);
      if (c) classes.push(`rt-c-${c}`);
    }
    const size = style["font-size"];
    if (size && !ctx.heading) {
      const px = toPx(size);
      if (px) {
        const s = mapSize(px, report);
        if (s) classes.push(`rt-s-${s}`);
      }
    }
    const family = style["font-family"] ?? (tag === "FONT" ? el.getAttribute("face") : null);
    if (family) {
      const f = mapFont(family, report);
      if (f) classes.push(`rt-f-${f}`);
    }
    if (/fixed|absolute|sticky/i.test(style.position ?? "") || (style.float && !/none/i.test(style.float)))
      report.layout += 1;
    if (classes.length) wrap("span", classes.join(" "));
    return container;
  }

  // Très grand texte (≥ 26 px, sur au moins 80 % du bloc) : un titre, comme dans Word.
  function blockSize(el: Element): number {
    const sizes = [el, ...Array.from(el.querySelectorAll(`[${STYLE_ATTR}]`))]
      .map((e) => toPx(styleOf(e)["font-size"] ?? ""))
      .filter((x): x is number => !!x);
    return sizes.length ? Math.max(...sizes) : 0;
  }

  // Numérotation a), i., A. : le schéma ne connaît que 1, 2, 3 ; chaque liste ramenée est dite dans la note.
  function countNumbering(el: Element) {
    if (el.tagName !== "OL") return;
    const type = (el.getAttribute("type") ?? "") + (styleOf(el)["list-style-type"] ?? "");
    if (/[aAiI]|alpha|roman|latin/.test(type)) report.numbering += 1;
  }

  function walk(node: Node, parent: Element, ctx: { heading: boolean }) {
    for (const child of Array.from(node.childNodes)) {
      if (child.nodeType === Node.TEXT_NODE) {
        const text = (child.nodeValue ?? "").replace(/[\r\n\t ]+/g, " ");
        if (!text.trim() && (parent === out || /^(UL|OL|TABLE|TBODY|THEAD|TR)$/.test(parent.tagName)))
          continue;
        if (parent === out) {
          const p = make("p");
          p.textContent = text;
          out.appendChild(p);
        } else parent.appendChild(doc.createTextNode(text));
        continue;
      }
      if (child.nodeType !== Node.ELEMENT_NODE) continue;
      const el = child as Element;
      const tag = el.tagName.toUpperCase();
      const style = styleOf(el);
      if (tag === "IMG") {
        report.images += 1;
        continue;
      }
      if (DROP.test(tag) || tag.includes(":")) {
        if (/^(V|W):/.test(tag) && el.querySelector("img, v\\:imagedata")) report.images += 1;
        continue;
      }
      if (/ignore/i.test(style["mso-list"] ?? "")) continue; // marqueur de puce Word
      if (tag === "BR") {
        parent.appendChild(make("br"));
        continue;
      }
      if (tag === "TABLE") {
        const table = make("table");
        (parent === out ? out : parent).appendChild(table);
        Array.from((el as HTMLTableElement).rows).forEach((row, ri) => {
          const tr = make("tr");
          table.appendChild(tr);
          const header = ri === 0 && Array.from(row.cells).every((c) => c.tagName === "TH");
          Array.from(row.cells).forEach((cell) => {
            const td = make(header ? "th" : "td");
            for (const a of ["colspan", "rowspan"]) {
              const v = cell.getAttribute(a);
              if (v && /^\d{1,2}$/.test(v) && v !== "1") td.setAttribute(a, v);
            }
            tr.appendChild(td);
            const p = make("p");
            td.appendChild(p);
            walkInline(cell, p, ctx);
          });
        });
        continue;
      }
      if (tag === "UL" || tag === "OL") {
        // Numérotation a), i., A. : le schéma ne connaît que 1, 2, 3 ; dit dans la note (geste réel 20h04, mineur).
        countNumbering(el);
        const list = make(tag.toLowerCase());
        parent.appendChild(list);
        walk(el, list, ctx);
        continue;
      }
      if (tag === "LI") {
        const list = /^(UL|OL)$/.test(parent.tagName) ? parent : parent.appendChild(make("ul"));
        const li = make("li");
        list.appendChild(li);
        const p = make("p");
        li.appendChild(p);
        const host = inline(el, p, ctx); // couleur, gras… posés sur la puce elle-même (page web) : gardés
        // Une sous-liste HTML dans la puce reste une sous-liste.
        for (const sub of Array.from(el.childNodes)) {
          if (sub.nodeType === Node.ELEMENT_NODE && /^(UL|OL)$/.test((sub as Element).tagName)) {
            countNumbering(sub as Element); // sous-liste i. dans une liste a) : comptée elle aussi (regeste de e8f3d51d)
            const nested = make((sub as Element).tagName.toLowerCase());
            li.appendChild(nested);
            walk(sub, nested, ctx);
          } else inlineNode(sub, host, ctx);
        }
        trimStart(p);
        continue;
      }
      const list = (tag === "P" || tag === "DIV") && parent === out ? wordList(el) : null;
      if (list) {
        report.lists += 1;
        const kind = list.ordered ? "ol" : "ul";
        let host: Element = out;
        let current: Element | null = null;
        for (let level = 1; level <= list.level; level++) {
          let last = host.lastElementChild;
          const fits =
            last &&
            (level === 1
              ? last.tagName.toLowerCase() === kind && last.hasAttribute("data-w")
              : /^(UL|OL)$/.test(last.tagName));
          if (!fits) {
            last = make(level === list.level ? kind : kind);
            last.setAttribute("data-w", "1");
            // Une fois par LISTE a), i. (pas par élément) : à la naissance de la liste de ce niveau.
            if (level === list.level && list.ordered && !list.decimal) report.numbering += 1;
            host.appendChild(last);
          }
          current = last as Element;
          if (level < list.level) {
            let lastLi = current.lastElementChild;
            if (!lastLi) {
              lastLi = make("li");
              lastLi.appendChild(make("p"));
              current.appendChild(lastLi);
            }
            host = lastLi;
          }
        }
        const li = make("li");
        const p = make("p");
        li.appendChild(p);
        current?.appendChild(li);
        walkInline(el, inline(el, p, ctx), ctx);
        trimStart(p);
        continue;
      }
      if (BLOCK.test(tag)) {
        const hasBlocks = Array.from(el.children).some((x) =>
          /^(P|DIV|H[1-6]|UL|OL|TABLE|BLOCKQUOTE)$/.test(x.tagName),
        );
        if (parent !== out) {
          if (parent.textContent?.trim() && parent.lastChild?.nodeName !== "BR")
            parent.appendChild(make("br"));
          walkInline(el, inline(el, parent, ctx), ctx);
          continue;
        }
        if (hasBlocks && tag !== "BLOCKQUOTE") {
          walk(el, parent, ctx);
          continue;
        }
        const cls = el.getAttribute("class") ?? "";
        const big = blockSize(el);
        let blockTag = "p";
        if (tag === "BLOCKQUOTE") blockTag = "blockquote";
        else if (tag === "H1" || /MsoTitle/.test(cls) || big >= 32) blockTag = "h1";
        else if (tag === "H2" || /MsoSubtitle|MsoHeading/.test(cls) || big >= 26) blockTag = "h2";
        else if (/^H[3-6]$/.test(tag)) blockTag = "h3";
        if (blockTag === "blockquote") {
          const q = make("blockquote");
          out.appendChild(q);
          const p = make("p");
          q.appendChild(p);
          walkInline(el, p, ctx);
          continue;
        }
        const block = make(blockTag);
        const align = (style["text-align"] ?? el.getAttribute("align") ?? "").toLowerCase();
        if (/^(center|right|justify)$/.test(align)) block.className = `rt-al-${align}`;
        out.appendChild(block);
        const heading = blockTag !== "p";
        walkInline(el, inline(el, block, { heading }), { heading });
        if (!block.textContent?.trim()) block.remove();
        continue;
      }
      // En ligne (dont SPAN, FONT, B, I, A…).
      if (parent === out) {
        const p = make("p");
        out.appendChild(p);
        walkInline(el, inline(el, p, ctx), ctx);
        trimStart(p);
        continue;
      }
      walkInline(el, inline(el, parent, ctx), ctx);
    }
  }
  function walkInline(node: Node, parent: Element, ctx: { heading: boolean }) {
    for (const child of Array.from(node.childNodes)) inlineNode(child, parent, ctx);
  }
  function inlineNode(child: Node, parent: Element, ctx: { heading: boolean }) {
    if (child.nodeType === Node.TEXT_NODE) {
      parent.appendChild(doc.createTextNode((child.nodeValue ?? "").replace(/[\r\n\t ]+/g, " ")));
      return;
    }
    if (child.nodeType !== Node.ELEMENT_NODE) return;
    const el = child as Element;
    const tag = el.tagName.toUpperCase();
    if (tag === "IMG") {
      report.images += 1;
      return;
    }
    if (DROP.test(tag) || tag.includes(":") || /ignore/i.test(styleOf(el)["mso-list"] ?? "")) return;
    if (tag === "BR") {
      parent.appendChild(make("br"));
      return;
    }
    if (/^(UL|OL|TABLE)$/.test(tag) || BLOCK.test(tag)) {
      if (parent.textContent?.trim() && parent.lastChild?.nodeName !== "BR") parent.appendChild(make("br"));
    }
    walkInline(el, inline(el, parent, ctx), ctx);
  }
  // Blancs laissés au début d'une puce Word par le marqueur retiré.
  function trimStart(p: Element) {
    let first = p.firstChild;
    while (first && first.nodeType === Node.ELEMENT_NODE && first.firstChild) first = first.firstChild;
    if (first && first.nodeType === Node.TEXT_NODE)
      first.nodeValue = (first.nodeValue ?? "").replace(/^[\s\u00a0]+/, "");
  }

  walk(source.body as unknown as Node, out, { heading: false });
  out.querySelectorAll("[data-w]").forEach((e) => e.removeAttribute("data-w"));
  out.querySelectorAll("p").forEach((p) => {
    if (!p.textContent?.replace(/[\s\u00a0]+/g, "") && !p.querySelector("br") && !p.closest("li, td, th"))
      p.remove();
  });
  return { html: out.innerHTML, report };
}
