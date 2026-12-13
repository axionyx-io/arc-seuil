// @vitest-environment node
// Exigences couvertes : V2 point 16 (import PDF éditable), CDC de la V2 §16 P3 (banc de fidélité automatique, seuils
// bloquants).
// Banc de fidélité : chaque PDF de spec/fixtures/pdf_import a été imprimé par Chromium depuis un HTML CONNU
// (script/pdf_import/print_bench.sh) ; la vérité est ce HTML. La reconstruction (extract + layout) est mesurée contre
// elle : caractères, ordre de lecture, titres, listes, tableaux, gras, italique, couleurs, alignements, images, en-têtes
// et pieds répétés retirés. Un seuil manqué fait échouer la suite (P3 : « seuils bloquants »).
import { describe, expect, it } from "vitest";
import { existsSync, readFileSync, readdirSync } from "node:fs";
// @ts-expect-error jsdom (dépendance de Vitest) n'a pas de déclarations de types dans le projet
import { JSDOM as UntypedJSDOM } from "jsdom";
import { getDocument, OPS } from "pdfjs-dist/legacy/build/pdf.mjs";
import { extractPdf } from "./extract";
import { reconstruct } from "./layout";
import { IMAGE_MARK, type Reconstruction } from "./model";
import { PDF_OPTIONS } from "./options";

const JSDOM = UntypedJSDOM as new (html: string) => { window: Window };

const DIR = "spec/fixtures/pdf_import";
// Normalisation de la comparaison (pi-M3, DÉFINIE ici et nulle part ailleurs), appliquée à la vérité ET au résultat :
// 1. NFKC (ligatures « ﬁ » → « fi », espaces insécables → espace, formes de compatibilité) ;
// 2. retirés : trait d'union conditionnel U+00AD (coupure de mot du HTML source) et séparateur invisible U+2063 ;
// 3. traits d'union U+2010 et U+2011 → « - » (Chromium dessine le trait d'une coupure en U+2010) ;
// 4. toute suite de blancs → un espace (la mise en page du PDF n'a pas de blancs significatifs).
// Rien d'autre : ni casse, ni ponctuation, ni accents, ni chiffres ne sont ramenés.
const norm = (s: string) =>
  s.normalize("NFKC").replace(/[­⁣]/g, "").replace(/[‐‑]/g, "-").replace(/\s+/g, " ").trim();

export async function importFixture(name: string): Promise<Reconstruction> {
  const data = new Uint8Array(readFileSync(`${DIR}/${name}.pdf`));
  const doc = await getDocument({ data, ...PDF_OPTIONS }).promise;
  return reconstruct(await extractPdf(doc, OPS as unknown as Record<string, number>));
}

// Texte d'un document, un blanc après chaque bloc (sinon « site » + « Bienvenue » collés faussent l'ordre des mots).
function spaced(doc: Document): string {
  doc.querySelectorAll("p, h1, h2, h3, li, td, th, div, br").forEach((e) => e.after(doc.createTextNode(" ")));
  doc.querySelectorAll("ul, ol, table").forEach((e) => e.before(doc.createTextNode(" ")));
  return norm(doc.body.textContent ?? "");
}

interface Truth {
  text: string;
  paragraphs: string[]; // chaque paragraphe doit se retrouver ENTIER dans un seul bloc (pi2-M1 : colonnes)
  textOnly?: boolean; // vérité en texte seul (PDF d'un autre producteur) : texte, ordre et paragraphes seulement
  headings: string[];
  items: string[];
  tables: string[][][];
  bold: string[];
  italic: string[];
  underlined: string[];
  colored: string[];
  aligned: string[];
  images: number;
  chrome: string[];
}

function truthOf(name: string): Truth {
  if (existsSync(`${DIR}/src/${name}.txt`)) {
    const lines = readFileSync(`${DIR}/src/${name}.txt`, "utf8").split("\n").map(norm).filter(Boolean);
    const none = {
      headings: [],
      items: [],
      tables: [],
      bold: [],
      italic: [],
      underlined: [],
      colored: [],
      aligned: [],
    };
    return { text: lines.join(" "), paragraphs: lines, textOnly: true, images: 0, chrome: [], ...none };
  }
  // `.truth` : vérité HTML d'un PDF venu d'ailleurs (revue, geste), jamais réimprimé par print_bench.sh.
  const source = existsSync(`${DIR}/src/${name}.truth`)
    ? `${DIR}/src/${name}.truth`
    : `${DIR}/src/${name}.html`;
  const doc = new JSDOM(readFileSync(source, "utf8")).window.document;
  const chrome = Array.from(doc.querySelectorAll("[data-bench=chrome]")).map((e) =>
    norm(e.textContent ?? ""),
  );
  doc.querySelectorAll("[data-bench=chrome], style").forEach((e) => e.remove());
  // Blanc voulu par l'auteur mais rendu par la seule POSITION (Word, sans caractère espace) : il compte dans la vérité.
  doc.querySelectorAll("[data-bench=space-before]").forEach((e) => e.before(" "));
  const own = (li: Element) =>
    norm(
      Array.from(li.childNodes)
        .filter((n) => !/^(UL|OL)$/.test((n as Element).tagName ?? ""))
        .map((n) => n.textContent)
        .join(""),
    );
  const depth = (li: Element) => {
    let d = 0;
    for (let p = li.parentElement; p; p = p.parentElement) if (/^(UL|OL)$/.test(p.tagName)) d++;
    return d;
  };
  const text = spaced(doc);
  return {
    text,
    paragraphs: Array.from(doc.querySelectorAll("p"))
      .filter((p) => !p.closest("li, table"))
      .map((p) => norm(p.textContent ?? ""))
      .filter(Boolean),
    headings: Array.from(doc.querySelectorAll("h1, h2, h3")).map(
      (h) => `${h.tagName}:${norm(h.textContent ?? "")}`,
    ),
    items: Array.from(doc.querySelectorAll("li")).map(
      (li) => `${li.parentElement!.tagName}${depth(li)}:${own(li)}`,
    ),
    tables: Array.from(doc.querySelectorAll("table")).map((t) =>
      Array.from(t.querySelectorAll("tr")).map((tr) =>
        Array.from(tr.querySelectorAll("td, th")).map((c) => norm(c.textContent ?? "")),
      ),
    ),
    bold: Array.from(doc.querySelectorAll("b, strong")).map((e) => norm(e.textContent ?? "")),
    italic: Array.from(doc.querySelectorAll("i, em")).map((e) => norm(e.textContent ?? "")),
    underlined: Array.from(doc.querySelectorAll("u")).map((e) => norm(e.textContent ?? "")),
    colored: Array.from(doc.querySelectorAll("span[style*=color]")).map((e) => norm(e.textContent ?? "")),
    aligned: Array.from(
      doc.querySelectorAll(
        "p[style*=text-align], h1[style*=text-align], h2[style*=text-align], h3[style*=text-align]",
      ),
    ).map((p) => `${/text-align:\s*(\w+)/.exec(p.getAttribute("style")!)![1]}:${norm(p.textContent ?? "")}`),
    images: doc.querySelectorAll("img").length,
    chrome,
  };
}

function resultOf(r: Reconstruction): Truth {
  const doc = new JSDOM(`<body>${r.html}</body>`).window.document;
  // Retour à la ligne dans un paragraphe (adresses) : un blanc pour la comparaison du texte.
  doc.querySelectorAll("br").forEach((e) => e.replaceWith(" "));
  const depth = (li: Element) => {
    let d = 0;
    for (let p = li.parentElement; p; p = p.parentElement) if (/^(UL|OL)$/.test(p.tagName)) d++;
    return d;
  };
  const own = (li: Element) =>
    norm(
      Array.from(li.querySelectorAll(":scope > p"))
        .map((p) => p.textContent)
        .join(" "),
    );
  doc.querySelectorAll("p").forEach((p) => {
    if (p.textContent?.includes(IMAGE_MARK)) p.remove();
  });
  // Blocs : paragraphes et titres hors listes et tableaux, puces, et chaque tableau entier (cellules séparées d'un blanc).
  const blocks = [
    ...Array.from(doc.querySelectorAll("p, h1, h2, h3"))
      .filter((e) => !e.closest("li, table"))
      .map((e) => norm(e.textContent ?? "")),
    ...Array.from(doc.querySelectorAll("li")).map((li) => own(li)),
    ...Array.from(doc.querySelectorAll("table")).map((t) =>
      norm(
        Array.from(t.querySelectorAll("td, th"))
          .map((c) => c.textContent)
          .join(" "),
      ),
    ),
  ];
  const text = spaced(doc);
  return {
    text,
    paragraphs: blocks,
    headings: Array.from(doc.querySelectorAll("h1, h2, h3")).map(
      (h) => `${h.tagName}:${norm(h.textContent ?? "")}`,
    ),
    items: Array.from(doc.querySelectorAll("li")).map(
      (li) => `${li.parentElement!.tagName}${depth(li)}:${own(li)}`,
    ),
    tables: Array.from(doc.querySelectorAll("table")).map((t) =>
      Array.from(t.querySelectorAll("tr")).map((tr) =>
        Array.from(tr.querySelectorAll("td, th")).map((c) => norm(c.textContent ?? "")),
      ),
    ),
    bold: Array.from(doc.querySelectorAll("strong")).map((e) => norm(e.textContent ?? "")),
    italic: Array.from(doc.querySelectorAll("em")).map((e) => norm(e.textContent ?? "")),
    underlined: Array.from(doc.querySelectorAll("u")).map((e) => norm(e.textContent ?? "")),
    colored: Array.from(doc.querySelectorAll("span[style*=color]")).map((e) => norm(e.textContent ?? "")),
    aligned: Array.from(doc.querySelectorAll("[style*=text-align]")).map(
      (p) => `${/text-align:\s*(\w+)/.exec(p.getAttribute("style")!)![1]}:${norm(p.textContent ?? "")}`,
    ),
    images: r.images.length,
    chrome: [],
  };
}

// Part des caractères de la vérité retrouvés (multiensemble, blancs exclus) ; diffChars dit en plus ce qui est AJOUTÉ.
export function charCoverage(truth: string, got: string): number {
  const count = new Map<string, number>();
  for (const c of got.replace(/\s/g, "")) count.set(c, (count.get(c) ?? 0) + 1);
  const chars = [...truth.replace(/\s/g, "")];
  let found = 0;
  for (const c of chars) {
    const n = count.get(c) ?? 0;
    if (n > 0) {
      found++;
      count.set(c, n - 1);
    }
  }
  return chars.length ? found / chars.length : 1;
}

// Ordre de lecture : plus longue sous-suite commune des mots, rapportée aux mots de la vérité.
export function orderScore(truth: string, got: string): number {
  const a = truth.split(" ");
  const b = got.split(" ");
  let prev = new Array<number>(b.length + 1).fill(0);
  for (let i = 1; i <= a.length; i++) {
    const cur = new Array<number>(b.length + 1).fill(0);
    for (let j = 1; j <= b.length; j++)
      cur[j] = a[i - 1] === b[j - 1] ? prev[j - 1]! + 1 : Math.max(prev[j]!, cur[j - 1]!);
    prev = cur;
  }
  return a.length ? prev[b.length]! / a.length : 1;
}

// Seuils bloquants (P3, plan §3.6) : 100 % des caractères, aucun ajouté, et 100 % de l'ordre des mots, après la
// normalisation ci-dessus ; structure EXACTE pour les PDF produits depuis un HTML connu.
const THRESHOLDS = { chars: 1, order: 1 };
const FIXTURES = readdirSync(DIR)
  .filter((f) => /^\d\d_.*\.pdf$/.test(f) && !f.startsWith("9"))
  .map((f) => f.replace(/\.pdf$/, ""))
  .sort();

describe("banc de fidélité de l'import PDF (P3)", () => {
  it("compte au moins les 8 PDF du plan et les 3 PDF réalistes (« marketing ») de la démonstration", () => {
    expect(FIXTURES.length).toBeGreaterThanOrEqual(11);
    expect(FIXTURES).toEqual(
      expect.arrayContaining(["10_reglement_interieur", "11_consignes_securite", "12_plaquette_accueil"]),
    );
  });

  it.each(FIXTURES)("%s : texte, ordre, structure et mise en forme fidèles", async (name) => {
    const truth = truthOf(name);
    const r = await importFixture(name);
    const got = resultOf(r);
    // Mot composé recollé en fin de ligne (cs4-M1) : admis seulement s'il est CITÉ dans une zone ; le mot cité est remis
    // à sa forme de la vérité (« rendez-vous ») avant de comparer, rien d'autre ne change.
    for (const z of r.report.zones.filter((x) => x.kind === "rejoined_word")) {
      const w = z.excerpt;
      const form = [...w].map((_, k) => `${w.slice(0, k)}-${w.slice(k)}`).find((h) => truth.text.includes(h));
      if (!form) continue;
      got.text = got.text.replace(w, form);
      got.paragraphs = got.paragraphs.map((p) => p.split(w).join(form));
    }
    const scores = { chars: charCoverage(truth.text, got.text), order: orderScore(truth.text, got.text) };
    expect(diffChars(truth.text, got.text), `${name} : caractères perdus (<0) ou ajoutés (>0)`).toEqual({});
    expect(scores.chars, `${name} : caractères`).toBeGreaterThanOrEqual(THRESHOLDS.chars);
    if (scores.order < THRESHOLDS.order) console.log(name, "\nVÉRITÉ :", truth.text, "\nOBTENU :", got.text);
    expect(scores.order, `${name} : ordre de lecture`).toBeGreaterThanOrEqual(THRESHOLDS.order);
    for (const p of truth.paragraphs)
      expect(
        got.paragraphs.some((b) => b.includes(p)),
        `${name} : paragraphe entier dans un seul bloc « ${p.slice(0, 50)}… »`,
      ).toBe(true);
    if (truth.textOnly) return;
    expect(got.headings, `${name} : titres`).toEqual(truth.headings);
    expect(got.items, `${name} : listes`).toEqual(truth.items);
    expect(got.tables, `${name} : tableaux`).toEqual(truth.tables);
    for (const b of truth.bold)
      expect(
        got.bold.some((g) => g.includes(b)),
        `${name} : gras « ${b} »`,
      ).toBe(true);
    for (const i of truth.italic)
      expect(
        got.italic.some((g) => g.includes(i)),
        `${name} : italique « ${i} »`,
      ).toBe(true);
    for (const c of truth.colored)
      expect(
        got.colored.some((g) => g.includes(c)),
        `${name} : couleur « ${c} »`,
      ).toBe(true);
    expect(
      got.underlined,
      `${name} : soulignés EXACTS (ni perdus, ni bordure prise pour un souligné)`,
    ).toEqual(truth.underlined);
    expect(got.aligned, `${name} : alignements`).toEqual(expect.arrayContaining(truth.aligned));
    expect(got.images, `${name} : images`).toBe(truth.images);
    for (const c of truth.chrome)
      expect(got.text.includes(c), `${name} : en-tête/pied « ${c} » retiré`).toBe(false);
  });

  it("08_pages : en-tête et pied répétés retirés, mot coupé en fin de ligne recollé", async () => {
    const r = await importFixture("08_pages");
    expect(r.report.repeated).toBeGreaterThanOrEqual(4);
    expect(r.report.joined).toBe(1);
    expect(r.html).toContain("reconstruction complète");
  });

  it("04_tableau_sans_traits : tableau reconstruit mais signalé « à vérifier »", async () => {
    const r = await importFixture("04_tableau_sans_traits");
    expect(r.report.zones.map((z) => z.kind)).toEqual(["unruled_table"]);
    expect(r.report.zones[0]!.excerpt).toContain("Réception");
  });

  it("images à leur taille d'origine : logo du règlement à 25 % à gauche, jamais 100 % par défaut (geste 08/12 M1)", async () => {
    const r = await importFixture("10_reglement_interieur");
    expect(r.imageLayouts).toEqual([{ width: 25, align: "left" }]);
  });

  // PDF Word réels (4 menus publiés, 08/12, non versionnés) : défauts reproduits par 16_menu_semaine (Chromium).
  // Regeste relecture2 et revue Axionyx du 08/12 : UN exemple par cause, chacun sur un PDF de synthèse qui
  // reproduit la mécanique des PDF Word réels (non versionnés) et ROUGE sur le code d'avant son correctif
  // (journaux de recette du point 16).
  const cellsOf = (html: string) =>
    Array.from(new JSDOM(`<body>${html}</body>`).window.document.querySelectorAll("table tr")).map((tr) =>
      Array.from(tr.querySelectorAll("td, th")).map((c) =>
        Array.from(c.querySelectorAll("p")).map((p) => norm(p.textContent ?? "")),
      ),
    );
  // Lignes devinées regroupées (zw-m2) : chaque ligne d'un groupe compte comme une zone layout_guess.
  const kinds = (
    r: { report: { zones: { kind: string; excerpt: string; lines?: string[] }[] } },
    kind: string,
  ) =>
    r.report.zones.flatMap((z) =>
      z.kind === kind
        ? [z.excerpt]
        : kind === "layout_guess" && z.kind === "layout_guess_group"
          ? (z.lines ?? [])
          : [],
    );

  it("16 (menu façon Word) : tableau à filets horizontaux seuls lu ligne à ligne, un plat par paragraphe de cellule, logo petit", async () => {
    const r = await importFixture("16_menu_semaine");
    const cells = cellsOf(r.html);
    expect(cells[0]).toEqual([
      ["Lundi 19.10"],
      ["Salade", "Brochette de viande grillée", "Tomate au four", "Pommes frites"],
    ]);
    expect(cells).toHaveLength(5);
    const doc = new JSDOM(`<body>${r.html}</body>`).window.document;
    const outside = Array.from(doc.querySelectorAll("p"))
      .filter((p) => !p.closest("table") && !p.textContent?.includes(IMAGE_MARK))
      .map((p) => norm(p.textContent ?? ""));
    expect(outside).toEqual(expect.arrayContaining(["Potage du jour", "ou", "Salade de saison", "CHF 18.-"]));
    expect(r.imageLayouts).toEqual([{ width: 25, align: "left" }]);
  });

  it("cause (1) fusion : une ligne pleine d'une colonne « liste » ne colle pas la suivante, et la décision est signalée", async () => {
    const r = await importFixture("16_menu_semaine");
    expect(cellsOf(r.html)[4]![1]).toEqual([
      "Filets de cabillaud, beurre blanc au citron vert (Atlantique)",
      "Brocolis",
      "Pommes nature",
    ]);
    expect(kinds(r, "layout_guess")).toEqual(["Brocolis"]);
  });

  it("cause (2) espaces : un blanc posé par la seule position (2,1 pt entre un corps 10 et un corps 14) est rendu et signalé ; les mots collés restent collés", async () => {
    const r = await importFixture("17_word_espaces");
    expect(r.html).toContain("<p>Saucisse de chevreuil (HU) chou rouge et frites</p>");
    expect(r.html).toContain("<p>Jarret d'agneau (IRL), purée et légumes</p>");
    expect(r.html).toContain("12,50 l'assiette, servi à l'arbre");
    expect(kinds(r, "inferred_space")).toEqual([
      "Saucisse de chevreuil (HU) chou rouge et frites",
      "Jarret d'agneau (IRL), purée et légumes",
    ]);
  });

  it("cause (5) justifié façon Word : mots posés un à un, blancs élargis, ni blanc perdu ni blanc en trop", async () => {
    const r = await importFixture("17_word_espaces");
    const p = Array.from(new JSDOM(`<body>${r.html}</body>`).window.document.querySelectorAll("p"))
      .map((x) => x.textContent ?? "")
      .find((t) => t.startsWith("Le visiteur"));
    expect(p).toBe(
      "Le visiteur porte son badge de manière visible pendant toute la durée de sa présence sur le site et le rend à la réception au moment de son départ. Il reste accompagné de son hôte dans les zones protégées.",
    );
  });

  it("cause (3) invisible : un texte recouvert par un autre (00726 sous le potage) est écarté et signalé", async () => {
    const r = await importFixture("16_menu_semaine");
    expect(r.html).not.toContain("00726");
    expect(kinds(r, "hidden_text")).toEqual(["00726"]);
  });

  it("cause (4) centrage, cs-M2 : trois lignes centrées dont celle du milieu pleine largeur restent trois paragraphes centrés", async () => {
    const r = await importFixture("18_centre_pleine_largeur");
    expect(r.html).toContain('<p style="text-align:center">Plat du jour</p>');
    expect(r.html).toMatch(/<p style="text-align:center">Saucisse de chevreuil[^<]*légumes du marché<\/p>/);
    expect(r.html).toContain('<p style="text-align:center">Prix : douze francs</p>');
    expect(kinds(r, "layout_guess").length).toBeGreaterThan(0);
  });

  it("cause (4) centrage, mentions de bas de page (word_1, word_3) : centrées sur un cadre à marges inégales", async () => {
    const r = await importFixture("18_centre_pleine_largeur");
    expect(r.html).toMatch(/<p style="text-align:center">https:\/\/exemple\.ch\/ nos menus/);
    expect(r.html).toMatch(/<p style="text-align:center">Pour plus d'informations/);
  });

  it("filigrane : pivoté ou géant et pâle, écarté et signalé, jamais un titre", async () => {
    const r = await importFixture("19_filigrane_fonds");
    expect(r.html).not.toMatch(/BROUILLON|CONFIDENTIEL/);
    expect(r.html).toMatch(/^<h\d>Consignes d'accueil<\/h\d>/);
    expect(kinds(r, "watermark")).toEqual(["BROUILLON", "CONFIDENTIEL"]);
  });

  it("blanc sur blanc : gardé (rien de perdu) mais signalé ; le blanc sur fond foncé ne l'est pas", async () => {
    const r = await importFixture("19_filigrane_fonds");
    expect(r.html).toContain("TEXTE-BLANC-SUR-BLANC");
    expect(r.html).toContain("Bandeau blanc sur bleu foncé : lisible");
    expect(kinds(r, "pale_text")).toEqual(["TEXTE-BLANC-SUR-BLANC"]);
  });

  it("lignes de tableau en aplats colorés sans traits (bandeaux.pdf de relecture2) : « tableau probable », jamais sans alerte", async () => {
    const r = await importFixture("20_relecture2_bandeaux");
    expect(kinds(r, "probable_table")).toHaveLength(1);
    expect(kinds(r, "probable_table")[0]).toContain("En-tête Zone");
    expect(kinds(r, "pale_text")).toEqual(["FANTOME-BLANC-SUR-BLANC"]);
  });

  // Politique conservatrice d'Axionyx (08/12 07h07) : PDF de relecture2 (retraits, lettrine, justifié) et d'Axionyx
  // (c, e, f). Rouges sur eaa0b590.
  const paras = (html: string) =>
    Array.from(new JSDOM(`<body>${html}</body>`).window.document.querySelectorAll("p")).map((p) => ({
      text: norm(p.textContent ?? ""),
      align: p.getAttribute("style") ?? "",
    }));

  it("(A) retrait des deux côtés : un seul paragraphe, jamais coupé, jamais centré", async () => {
    const r = await importFixture("21_relecture2_retraits");
    const indented = paras(r.html).filter((p) => p.text.includes("Paragraphe en retrait des deux côtés."));
    expect(indented).toHaveLength(1);
    expect(indented[0]!.text).toMatch(/^Le visiteur se présente .* de son hôte dans les zones de production/);
    expect(
      paras(r.html)
        .filter((p) => p.align.includes("center"))
        .map((p) => p.text),
    ).toEqual(["Titre réellement centré"]);
  });

  it("(B) lettrine isolée (relecture2) : recollée au mot, jamais un titre, signalée", async () => {
    const r = await importFixture("22_relecture2_lettrine");
    expect(r.html).not.toMatch(/<h\d>L<\/h\d>/);
    expect(paras(r.html)[0]!.text).toMatch(/^Le visiteur se présente/);
    expect(kinds(r, "drop_cap")).toHaveLength(1);
  });

  it("(B) lettrine sur la ligne suivante (revue de code f.pdf) : ordre juste, recollée, signalée par sa cause", async () => {
    const r = await importFixture("26_cdc_lettrine");
    expect(paras(r.html)[0]!.text).toMatch(
      /^Le restaurant propose chaque jour .* producteurs locaux, choisis/,
    );
    expect(kinds(r, "drop_cap")).toHaveLength(1);
    expect(kinds(r, "inferred_space")).toEqual([]);
  });

  it("(B)(D) lettrine et exposants (revue de code c.pdf) : rien de centré en silence, exposants recollés à leur mot et signalés", async () => {
    const r = await importFixture("24_cdc_lettrine_exposants");
    expect(paras(r.html).filter((p) => p.align.includes("center"))).toEqual([]);
    expect(paras(r.html).map((p) => p.text)).toContain(
      "Les allergènes1 et les prix2 sont indiqués au dos de la carte, sous réserve de modifications.",
    );
    expect(kinds(r, "superscript")).toEqual(["1", "2"]);
    expect(kinds(r, "drop_cap")).toHaveLength(1);
  });

  it("(C) ligne isolée (lieu et date) : séparée du paragraphe justifié qui la précède, décision signalée", async () => {
    const r = await importFixture("23_relecture2_justifie");
    expect(paras(r.html).map((p) => p.text)).toEqual(
      expect.arrayContaining(["Lausanne, le 8 décembre", "Une ligne courte isolée."]),
    );
    expect(kinds(r, "layout_guess")).toContain("Lausanne, le 8 décembre");
  });

  it("(E) justification retrouvée : lignes pleines au même bord droit, dernière plus courte", async () => {
    const r = await importFixture("23_relecture2_justifie");
    expect(paras(r.html).filter((p) => p.align.includes("justify"))).toHaveLength(5);
  });

  it("(A) texte ordinaire (revue de code e.pdf) : aucune zone, aucun paragraphe coupé sur un mot large (« accompagne »)", async () => {
    const r = await importFixture("25_cdc_texte_ordinaire");
    expect(r.report.zones).toEqual([]);
    expect(
      paras(r.html)
        .map((p) => p.text)
        .join("\n"),
    ).toContain("service de sécurité, qui accompagne le visiteur");
  });

  it("(D) paragraphe qui passe d'une colonne à l'autre : fusion qui contredit un indice, donc signalée", async () => {
    const r = await importFixture("13_cdc_colonnes");
    expect(kinds(r, "layout_guess")).toEqual([
      expect.stringContaining("rejoignez le point de / rassemblement"),
    ]);
  });

  it("lignes courtes (adresse, horaires ; relecture2 adresses.pdf) : un retour à la ligne chacune, jamais un seul fil", async () => {
    const r = await importFixture("28_relecture2_adresses");
    expect(r.html).toContain("<p>Acme SA<br>Service accueil</p>");
    expect(r.html).toContain(
      "<p>Rue de l'Industrie 12<br>1400 Yverdon-les-Bains<br>Téléphone 022 000 00 10</p>",
    );
    expect(r.html).toContain(
      "<p>Lundi : 7 h 30 – 17 h 30<br>Mardi : 7 h 30 – 17 h 30<br>Vendredi : 7 h 30 – 16 h 00</p>",
    );
  });

  it("une phrase coupée dans un cadre étroit reste un seul fil (08_pages)", async () => {
    const r = await importFixture("08_pages");
    expect(r.html).toContain("Une procédure de reconstruction complète est prévue.");
  });

  it("césures (cs4-M1) : U+00AD recollé sans zone, majuscule = tiret gardé, tiret ordinaire recollé et le mot CITÉ", async () => {
    const r = await importFixture("27_cesures");
    expect(r.html).toBe(
      "<p>Le visiteur prend rendezvous à l'accueil de Saint-Gall, puis la reconstruction est prévue.</p>",
    );
    expect(kinds(r, "rejoined_word")).toEqual(["rendezvous"]);
  });

  it("césure d'un mot composé (revue de code h.pdf, cs4-M1) : jamais changé en silence, chaque « rendezvous » cité", async () => {
    const r = await importFixture("29_cdc_rendez_vous");
    const cited = kinds(r, "rejoined_word");
    expect(cited.length).toBeGreaterThan(0);
    expect(cited.every((w) => w === "rendezvous")).toBe(true);
    expect((r.html.match(/rendezvous/g) ?? []).length).toBe(cited.length);
  });

  it("trait d'union conditionnel non coupé en justifié (relecture2 sauts.pdf) : « l'entreprise », jamais « l'entre prise »", async () => {
    const r = await importFixture("31_relecture2_sauts");
    expect(r.html).toContain("La responsabilité de l’entreprise est engagée");
    expect(r.html).not.toContain("entre prise");
  });

  it("cs5-M1 encadré étroit (revue de code n.pdf) : phrase qui continue après une virgule, aucun retour à la ligne, doute signalé", async () => {
    const r = await importFixture("30_cdc_encadre_etroit");
    expect(r.html).toContain("Encadré étroit : en cas d'alarme, suivre les panneaux verts");
    expect(r.html).not.toContain("<br>suivre");
    expect(kinds(r, "layout_guess").some((z) => z.includes("en cas d'alarme, / suivre"))).toBe(true);
  });

  it("zw-m2 (relecture2 encadre.pdf, colonne de 160 px) : les lignes devinées consécutives forment une zone par groupe, avec leur nombre", async () => {
    const r = await importFixture("32_relecture2_encadre");
    expect(r.report.zones.map((z) => z.kind)).toEqual([
      "layout_guess_group",
      "layout_guess_group",
      "layout_guess_group",
    ]);
    for (const z of r.report.zones) expect(z.lines).toHaveLength(z.count!);
    expect(r.report.zones.reduce((n, z) => n + z.count!, 0)).toBe(18);
  });

  it("sauts.pdf (relecture2) : le blanc de largeur nulle de « ␠prise » est retiré, le texte voisin intact (garde de largeur prouvée par extract_blank.spec.ts)", async () => {
    const r = await importFixture("31_relecture2_sauts");
    expect(r.html).toContain("l’entreprise est engagée");
    expect(r.html).toContain("comme à Neuchâtel, y compris pour le");
  });

  it("15 (LibreOffice) : puces en glyphe de police symbole = vraie liste, aucune zone illisible, souligné et titre centré", async () => {
    const r = await importFixture("15_libreoffice_reglement");
    expect(r.report.zones).toEqual([]);
    expect(r.report.unreadableChars).toBe(0);
    expect(r.html).toContain("<u>rendu au départ</u>");
    expect(r.html).toMatch(/<h1 style="text-align:center">/);
    expect(r.html).not.toContain("<table><tr><td><p></p>");
  });

  it("03_tableau_trace : tableau tracé, en-tête en gras → ligne d'en-tête, sans zone à vérifier", async () => {
    const r = await importFixture("03_tableau_trace");
    expect(r.html).toContain("<th><p>Zone</p></th>");
    expect(r.report.zones).toEqual([]);
  });
});

// Écart par caractère (obtenu − vérité), blancs exclus : {} = mêmes caractères, mêmes nombres.
export function diffChars(truth: string, got: string) {
  const count = (s: string) => {
    const m = new Map<string, number>();
    for (const c of s.replace(/\s/g, "")) m.set(c, (m.get(c) ?? 0) + 1);
    return m;
  };
  const a = count(truth);
  const b = count(got);
  const out: Record<string, number> = {};
  for (const k of new Set([...a.keys(), ...b.keys()])) {
    const d = (b.get(k) ?? 0) - (a.get(k) ?? 0);
    if (d) out[`${k} U+${k.codePointAt(0)!.toString(16)}`] = d;
  }
  return out;
}
