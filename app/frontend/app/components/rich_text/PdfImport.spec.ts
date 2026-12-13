// Exigences couvertes : V2 point 16 (import PDF dans CHAQUE éditeur : Long, E-mail et Court, M12), CDC de la V2 §16 P5
// (réconciliation : rien n'est remplacé sans « Remplacer », « Insérer ici » ou « Annuler »), refus dits en clair.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createAppI18n } from "@/lib/i18n";
import RichTextEditor from "./RichTextEditor.vue";
import { IMAGE_MARK, type Reconstruction } from "@/lib/pdf_import/model";
import { PdfImportError } from "@/lib/pdf_import/extract";
import type { RichDoc } from "@/lib/rich_text/schema";

const result: Reconstruction = {
  html: `<h2>Article 1 — Accueil</h2><p>Le visiteur porte son <strong>badge</strong>.</p><table><tr><td><p>Lundi</p></td><td><p>8 h</p></td></tr></table>`,
  images: [],
  imagePages: [],
  imageLayouts: [],
  report: {
    pages: 2,
    sourceChars: 42,
    headings: 1,
    lists: 0,
    tables: 1,
    images: 0,
    repeated: 2,
    joined: 1,
    unreadableChars: 0,
    oversizedImages: 1,
    marks: 0,
    zones: [
      { kind: "unruled_table", page: 1, box: { x: 10, y: 10, w: 100, h: 40 }, excerpt: "Lundi | 8 h" },
      { kind: "scanned_page", page: 2, box: { x: 0, y: 0, w: 595, h: 842 }, excerpt: "" },
    ],
  },
};
const importPdf = vi.fn();
vi.mock("@/lib/pdf_import/index", () => ({
  importPdf: (...args: unknown[]) => importPdf(...args),
  imageBlob: vi.fn(async () => null),
  renderPage: vi.fn(async () => ({ width: 595, height: 842 })),
}));
void IMAGE_MARK;

const pdf = { loadingTask: { destroy: vi.fn() }, numPages: 1 };
const start: RichDoc = {
  type: "doc",
  content: [{ type: "paragraph", content: [{ type: "text", text: "Ancien texte" }] }],
};

function mountEditor(profile: "long" | "email" | "short", extra: Record<string, unknown> = {}) {
  return mount(RichTextEditor, {
    props: { modelValue: start, profile, context: "policy", label: "Corps", id: `ed-${profile}`, ...extra },
    global: { plugins: [createAppI18n("fr")] },
    attachTo: document.body,
  });
}

async function choose(wrapper: ReturnType<typeof mountEditor>) {
  const input = wrapper.get("[data-testid=rt-pdf-file] input[type=file]").element as HTMLInputElement;
  const file = new File(["%PDF-1.7"], "reglement.pdf", { type: "application/pdf" });
  Object.defineProperty(input, "files", { value: [file], configurable: true });
  input.dispatchEvent(new Event("change"));
  await flushPromises();
  await flushPromises();
}

// jsdom ne mesure rien : ProseMirror défile jusqu'au curseur après « Remplacer » (focus) ; mesures vides.
const empty = () =>
  ({ length: 0, item: () => null, [Symbol.iterator]: [][Symbol.iterator] }) as unknown as DOMRectList;
const proto = Range.prototype as unknown as Record<string, unknown>;
proto.getClientRects ??= empty;
proto.getBoundingClientRect ??= () => new DOMRect();
(Element.prototype as unknown as Record<string, unknown>).scrollIntoView ??= () => {};

afterEach(() => {
  importPdf.mockReset();
  document.body.innerHTML = "";
});

describe("Importer un PDF, dans chaque éditeur (M12)", () => {
  it.each(["long", "email", "short"] as const)(
    "profil %s : le bouton « Importer un PDF » est là, et ouvre un choix de fichier PDF",
    (profile) => {
      const wrapper = mountEditor(profile);
      const button = wrapper.get("[data-testid=rt-import-pdf]");
      expect(button.text()).toBe("Importer un PDF");
      expect(wrapper.get("[data-testid=rt-pdf-file] input").attributes("accept")).toContain(
        "application/pdf",
      );
      wrapper.unmount();
    },
  );

  it("l'éditeur de la réconciliation lui-même ne le propose pas (importable=false)", () => {
    const wrapper = mountEditor("long", { importable: false });
    expect(wrapper.find("[data-testid=rt-import-pdf]").exists()).toBe(false);
    wrapper.unmount();
  });
});

describe("réconciliation", () => {
  it("fenêtre MODALE (pi-M5) : aria-modal, reste de la page inert (le Tab n'en sort pas), focus rendu au bouton", async () => {
    importPdf.mockResolvedValue({ doc: pdf, result });
    const wrapper = mountEditor("long");
    const button = wrapper.get("[data-testid=rt-import-pdf]").element as HTMLButtonElement;
    button.focus();
    await choose(wrapper);
    const dialog = document.querySelector<HTMLElement>("[data-testid=pdf-import] [role=dialog]")!;
    expect(dialog.getAttribute("aria-modal")).toBe("true");
    expect(document.activeElement).toBe(dialog);
    const outside = Array.from(document.body.children).filter((el) => !el.contains(dialog));
    expect(outside.length).toBeGreaterThan(0);
    for (const el of outside) expect(el.hasAttribute("inert"), el.outerHTML.slice(0, 60)).toBe(true);
    expect(dialog.closest("[inert]")).toBeNull();
    dialog.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    await flushPromises();
    expect(document.querySelectorAll("[inert]")).toHaveLength(0);
    expect(document.activeElement).toBe(button);
    wrapper.unmount();
  });

  it("zone « Voir » : encadrée en SVG sur la page (aucun attribut style écrit)", async () => {
    importPdf.mockResolvedValue({ doc: pdf, result });
    const wrapper = mountEditor("long");
    await choose(wrapper);
    await flushPromises();
    document.querySelector<HTMLButtonElement>("[data-testid=pdf-zones] button")!.click();
    await flushPromises();
    const rect = document.querySelector(".pdf-import__zone rect")!;
    expect(rect.getAttribute("x")).toBe("10");
    expect(rect.getAttribute("width")).toBe("100");
    expect(document.querySelector(".pdf-import__zone")!.getAttribute("viewBox")).toBe("0 0 595 842");
    // Seule la vue de tableau de prosemirror-tables pose une largeur minimale par CSSOM (permis) ; rien de l'import.
    expect(document.querySelector("[data-testid=pdf-import] [style]:not(table):not(col)")).toBeNull();
    wrapper.unmount();
  });

  it("montre le rapport et les zones à vérifier ; le texte du champ ne change PAS avant « Remplacer »", async () => {
    importPdf.mockResolvedValue({ doc: pdf, result });
    const wrapper = mountEditor("long");
    await choose(wrapper);
    const dialog = document.querySelector("[data-testid=pdf-import] [role=dialog]")!;
    expect(dialog.getAttribute("aria-modal")).toBe("true");
    const report = document.querySelector("[data-testid=pdf-report]")!.textContent!;
    expect(report).toContain("1 titre(s)");
    expect(report).toContain("1 tableau(x)");
    expect(report).toContain("2 lignes d'en-tête ou de pied de page répétées retirées");
    expect(report).toContain("1 mot coupé en fin de ligne recollé");
    const zones = document.querySelector("[data-testid=pdf-zones]")!.textContent!;
    expect(zones).toContain("Tableau sans traits, page 1");
    expect(zones).toContain("Page 2 : image numérisée, non reprise"); // pi-M4
    expect(zones).not.toContain("« »");
    expect(report).toContain("1 image trop grande (plus de 16 millions de pixels) non reprise"); // pi-M1
    expect(document.querySelector(".pdf-import__result .ProseMirror")!.textContent).toContain(
      "Article 1 — Accueil",
    );
    expect(wrapper.emitted("update:modelValue")).toBeUndefined();
    (document.querySelector("[data-testid=pdf-replace]") as HTMLButtonElement).click();
    await flushPromises();
    const last = wrapper.emitted("update:modelValue")!.at(-1)![0] as { content: { type: string }[] };
    expect(last.content.map((n) => n.type)).toEqual(["heading", "paragraph", "table"]);
    expect(JSON.stringify(last)).not.toContain("Ancien texte");
    expect(wrapper.emitted("import-pdf")).toEqual([["fr"]]);
    expect(document.querySelector("[data-testid=pdf-import]")).toBeNull();
    wrapper.unmount();
  });

  it("taux et zones disent la même chose (geste 08/12) : caractères illisibles = moins de 100 % ; sans texte = « Aucun texte »", async () => {
    importPdf.mockResolvedValue({
      doc: pdf,
      result: { ...result, report: { ...result.report, sourceChars: 60, unreadableChars: 18 } },
    });
    let wrapper = mountEditor("long");
    await choose(wrapper);
    const share = document.querySelector(".pdf-import__share")!.textContent!;
    expect(share).toMatch(/^\s*\d{1,2} % du texte repris/);
    wrapper.unmount();
    document.body.innerHTML = "";
    importPdf.mockResolvedValue({
      doc: pdf,
      result: { ...result, html: "", report: { ...result.report, sourceChars: 0, zones: [] } },
    });
    wrapper = mountEditor("long");
    await choose(wrapper);
    expect(document.querySelector("[data-testid=pdf-no-text]")!.textContent).toBe("Aucun texte dans ce PDF.");
    expect(document.querySelector("[data-testid=pdf-report]")!.textContent).not.toContain("100 %");
    wrapper.unmount();
  });

  it("jamais « 100 % » quand une correction ou un doute reste (regeste 08/12) : 99 % au plus, et le dire", async () => {
    importPdf.mockResolvedValue({
      doc: pdf,
      result: {
        ...result,
        report: {
          ...result.report,
          sourceChars: 1,
          zones: [{ kind: "hidden_text", page: 1, box: { x: 0, y: 0, w: 10, h: 10 }, excerpt: "00726" }],
        },
      },
    });
    const wrapper = mountEditor("long");
    await choose(wrapper);
    expect(document.querySelector(".pdf-import__share")!.textContent).toMatch(/^\s*99 % du texte repris/);
    expect(document.querySelector("[data-testid=pdf-doubt]")!.textContent).toContain("vérifiez les zones");
    expect(document.querySelector("[data-testid=pdf-zones]")!.textContent).toContain(
      "Texte invisible dans le PDF, écarté, page 1",
    );
    wrapper.unmount();
  });

  it("zw-m2 : lignes devinées consécutives = UNE ligne dépliable (details/summary) qui les liste ; taux sous 100 %", async () => {
    importPdf.mockResolvedValue({
      doc: pdf,
      result: {
        ...result,
        report: {
          ...result.report,
          sourceChars: 1,
          zones: [
            {
              kind: "layout_guess_group",
              page: 1,
              box: { x: 0, y: 0, w: 10, h: 10 },
              excerpt: "a / b",
              count: 3,
              lines: ["a / b", "b / c", "c / d"],
            },
          ],
        },
      },
    });
    const wrapper = mountEditor("long");
    await choose(wrapper);
    expect(document.querySelector(".pdf-import__share")!.textContent).toMatch(/^\s*99 % du texte repris/);
    const group = document.querySelector("[data-testid=pdf-zone-group]") as HTMLDetailsElement;
    expect(group.tagName).toBe("DETAILS");
    expect(group.open).toBe(false);
    // Lot du 11/12, item 14 : le résumé disait « … — voir » au-dessus du bouton « Voir » ; un seul « Voir » reste.
    expect(group.querySelector("summary")!.textContent!.trim()).toBe(
      "3 lignes : mise en page devinée, page 1",
    );
    group.open = true;
    expect(group.textContent!.match(/\bvoir\b/gi)).toEqual(["Voir"]);
    expect(Array.from(group.querySelectorAll("ul li")).map((li) => li.textContent)).toEqual([
      "« a / b »",
      "« b / c »",
      "« c / d »",
    ]);
    wrapper.unmount();
  });

  it("« Insérer ici » garde le texte existant ; « Annuler » et Échap ne changent rien", async () => {
    importPdf.mockResolvedValue({ doc: pdf, result });
    const wrapper = mountEditor("long");
    await choose(wrapper);
    (document.querySelector("[data-testid=pdf-insert]") as HTMLButtonElement).click();
    await flushPromises();
    const inserted = JSON.stringify(wrapper.emitted("update:modelValue")!.at(-1)![0]);
    expect(inserted).toContain("Ancien texte");
    expect(inserted).toContain("Article 1 — Accueil");

    const other = mountEditor("email");
    await choose(other);
    (document.querySelector("[data-testid=pdf-cancel]") as HTMLButtonElement).click();
    await flushPromises();
    await choose(other);
    document
      .querySelector("[data-testid=pdf-import] [role=dialog]")!
      .dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    await flushPromises();
    expect(other.emitted("update:modelValue")).toBeUndefined();
    expect(document.querySelector("[data-testid=pdf-import]")).toBeNull();
    wrapper.unmount();
    other.unmount();
  });

  it("champ Court : le contenu repris n'a que des paragraphes, et le rapport dit ce qui a été ramené au texte", async () => {
    importPdf.mockResolvedValue({ doc: pdf, result });
    const wrapper = mountEditor("short");
    await choose(wrapper);
    expect(document.querySelector("[data-testid=pdf-report]")!.textContent).toContain(
      "Ce champ n'accepte que du texte",
    );
    (document.querySelector("[data-testid=pdf-replace]") as HTMLButtonElement).click();
    await flushPromises();
    const last = wrapper.emitted("update:modelValue")!.at(-1)![0] as { content: { type: string }[] };
    expect(new Set(last.content.map((n) => n.type))).toEqual(new Set(["paragraph"]));
    expect(JSON.stringify(last)).toContain("Lundi");
    wrapper.unmount();
  });

  // Geste du parcours (import_court_parcours_0812, Axionyx 08h43) : champ Court, 2 000 caractères au plus.
  const shortResult = (html: string, extra: Partial<Reconstruction["report"]> = {}): Reconstruction => ({
    ...result,
    html,
    report: { ...result.report, headings: 0, lists: 0, tables: 0, images: 0, zones: [], ...extra },
  });

  it("(a) limite du champ AVANT d'insérer : « Remplacer » dépasserait → dit N et M ; les boutons restent actifs", async () => {
    importPdf.mockResolvedValue({
      doc: pdf,
      result: shortResult(`<p>${"a".repeat(2100)}</p>`, { sourceChars: 2100 }),
    });
    const wrapper = mountEditor("short");
    await choose(wrapper);
    expect(document.querySelector("[data-testid=pdf-too-long]")!.textContent).toContain(
      "Ce champ accepte au plus 2000 caractères ; avec le texte importé il en aurait 2100.",
    );
    expect((document.querySelector("[data-testid=pdf-replace]") as HTMLButtonElement).disabled).toBe(false);
    wrapper.unmount();
  });

  it("(a) « Insérer ici » + texte existant dépasserait (Remplacer non) : averti avec le total, insertion possible", async () => {
    // 1 990 importés ; « Ancien texte » = 12 : Remplacer 1 990 (≤ 2 000), Insérer ici 2 002.
    importPdf.mockResolvedValue({
      doc: pdf,
      result: shortResult(`<p>${"a".repeat(1990)}</p>`, { sourceChars: 1990 }),
    });
    const wrapper = mountEditor("short");
    await choose(wrapper);
    expect(document.querySelector("[data-testid=pdf-too-long]")!.textContent).toContain(
      "Ce champ accepte au plus 2000 caractères ; inséré ici avec le texte existant, il en aurait 2002.",
    );
    (document.querySelector("[data-testid=pdf-insert]") as HTMLButtonElement).click();
    await flushPromises();
    expect(wrapper.emitted("update:modelValue")).toBeTruthy();
    wrapper.unmount();
  });

  it("(a) texte qui tient dans le champ : aucun avertissement de longueur", async () => {
    importPdf.mockResolvedValue({ doc: pdf, result: shortResult("<p>Court.</p>", { sourceChars: 6 }) });
    const wrapper = mountEditor("short");
    await choose(wrapper);
    expect(document.querySelector("[data-testid=pdf-too-long]")).toBeNull();
    wrapper.unmount();
  });

  it("(c) champ sans image : « image non reprise : ce champ n'accepte pas d'image », jamais « ajoutez-la par Image »", async () => {
    importPdf.mockResolvedValue({
      doc: pdf,
      result: {
        ...shortResult(`<p>Texte.</p><p>${IMAGE_MARK}0</p>`, { images: 1, sourceChars: 6 }),
        images: [{} as never],
      },
    });
    const wrapper = mountEditor("short");
    await choose(wrapper);
    const report = document.querySelector("[data-testid=pdf-report]")!.textContent!;
    expect(report).toContain("1 image non reprise : ce champ n'accepte pas d'image");
    expect(report).not.toContain("ajoutez-la");
    wrapper.unmount();
  });

  it("(b) aplatissement : seulement ce que CE PDF contient (titres et tableau ici, ni listes ni images)", async () => {
    importPdf.mockResolvedValue({ doc: pdf, result });
    const wrapper = mountEditor("short");
    await choose(wrapper);
    const line = document.querySelector("[data-testid=pdf-flattened]")!.textContent!;
    expect(line).toContain(
      "Ce champ n'accepte que du texte : titres et tableaux y deviennent des paragraphes.",
    );
    wrapper.unmount();
  });

  it("(b) pc-m1 : sans Intl.ListFormat (WebKit ancien), la phrase reste, en simple énumération", async () => {
    const original = Intl.ListFormat;
    (Intl as unknown as Record<string, unknown>).ListFormat = undefined;
    try {
      importPdf.mockResolvedValue({ doc: pdf, result });
      const wrapper = mountEditor("short");
      await choose(wrapper);
      expect(document.querySelector("[data-testid=pdf-flattened]")!.textContent).toContain(
        "Ce champ n'accepte que du texte : titres, tableaux y deviennent des paragraphes.",
      );
      wrapper.unmount();
    } finally {
      (Intl as unknown as Record<string, unknown>).ListFormat = original;
    }
  });

  it("(b) PDF de simples paragraphes dans un champ Court : aucune phrase d'aplatissement", async () => {
    importPdf.mockResolvedValue({ doc: pdf, result: shortResult("<p>Court.</p>", { sourceChars: 6 }) });
    const wrapper = mountEditor("short");
    await choose(wrapper);
    expect(document.querySelector("[data-testid=pdf-flattened]")).toBeNull();
    wrapper.unmount();
  });

  it.each([
    ["scanned", "Ce PDF est une image numérisée : le texte ne peut pas être repris."],
    ["too_large", "Ce PDF est trop lourd : 10 Mo au plus."],
    ["too_many_pages", "Ce PDF a trop de pages : 40 au plus."],
    ["timeout", "La lecture de ce PDF a pris plus de 20 secondes : elle a été arrêtée."],
    [
      "password",
      "Ce PDF est protégé par un mot de passe : enregistrez-en une copie sans mot de passe, puis importez-la.",
    ],
    ["damaged", "Ce PDF est incomplet ou endommagé : il ne peut pas être repris fidèlement."],
    [
      "no_unicode",
      "Le texte de ce PDF utilise une police sans correspondance de caractères : il ne peut pas être repris fidèlement.",
    ],
  ] as const)("refus %s : une phrase claire, aucun dialogue, le texte reste", async (c, message) => {
    importPdf.mockRejectedValue(new PdfImportError(c));
    const wrapper = mountEditor("long");
    await choose(wrapper);
    expect(wrapper.get("[data-testid=pdf-error]").text()).toBe(message);
    expect(document.querySelector("[data-testid=pdf-import]")).toBeNull();
    expect(wrapper.emitted("update:modelValue")).toBeUndefined();
    wrapper.unmount();
  });
});
