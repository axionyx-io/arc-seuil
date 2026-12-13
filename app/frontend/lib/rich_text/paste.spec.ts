// Exigences couvertes : V2 point 15 (collage depuis Word), geste réel du 02/12 19h02 (B1 listes, M4 pertes dites, M5 aucun
// lien fabriqué). Fragment au format presse-papiers de Word 365 (MsoListParagraph, mso-list, <![if !supportLists]>),
// spec/fixtures/files/paste/word365_lists.html : écrit d'après ce format, PAS capturé d'un vrai Word (aucun Word ici).
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { Editor, type JSONContent } from "@tiptap/core";
import { cleanPaste, isInternalPaste, neutralize, pastedImageFiles } from "./paste";
import { assetUrl, seuilExtensions } from "./extensions";

const word = readFileSync(resolve(process.cwd(), "spec/fixtures/files/paste/word365_lists.html"), "utf-8");
let editor: Editor | null = null;
afterEach(() => editor?.destroy());
function paste(html: string): JSONContent {
  editor = new Editor({
    extensions: seuilExtensions({ profile: "long", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
    content: "",
  });
  editor.commands.insertContent(cleanPaste(html).html);
  return editor.getJSON();
}
const text = (node: JSONContent): string => (node.text ?? "") + (node.content ?? []).map(text).join("");
const items = (list: JSONContent | undefined) =>
  (list?.content ?? []).map((li) => text(li.content?.[0] ?? {}));

describe("collage depuis Word (B1) : vraies listes, imbriquées comprises", () => {
  it("puces et numéros deviennent bulletList / orderedList, sans caractère de puce ni blancs", () => {
    const doc = paste(word);
    const lists = (doc.content ?? []).filter((n) => /List$/.test(n.type ?? ""));
    expect(lists.map((l) => l.type)).toEqual(["bulletList", "orderedList"]);
    const [bullets, numbers] = lists;
    expect(items(bullets)).toEqual(["Puce alpha", "Puce gamma"]);
    expect(bullets?.content?.[0]?.content?.[1]).toMatchObject({ type: "bulletList" });
    expect(items(bullets?.content?.[0]?.content?.[1])).toEqual(["Sous-puce bêta"]);
    expect(items(numbers)).toEqual(["Étape une", "Étape deux"]);
    expect(items(numbers?.content?.[0]?.content?.[1])).toEqual(["Sous-étape a"]);
    expect(JSON.stringify(doc)).not.toMatch(/·|\bo\u00a0|1\.\u00a0|Times New Roman/);
  });

  it("titre, centrage, couleur et surlignage gardés en classes du schéma ; ce qui change est compté", () => {
    const { report } = cleanPaste(word);
    const doc = paste(word);
    const [title, red] = doc.content ?? [];
    expect(title).toMatchObject({ type: "heading", attrs: { level: 1, textAlign: "center" } });
    expect(red).toMatchObject({ type: "paragraph", attrs: { textAlign: "center" } });
    const marks = red?.content?.[0]?.marks?.map((m) => m.type);
    expect(marks).toEqual(expect.arrayContaining(["bold", "textStyle"]));
    expect(red?.content?.[0]?.marks?.find((m) => m.type === "textStyle")?.attrs?.color).toBeTruthy();
    expect(JSON.stringify(doc)).toContain('"highlight"');
    expect(report).toMatchObject({ word: true, lists: 6, images: 1, links: 1 });
    expect(report.sizes).toBeGreaterThan(0);
  });

  it("aucun lien fabriqué : « rapport.zip » reste du texte, seul le lien https collé est gardé (M5)", () => {
    const doc = JSON.stringify(paste(word));
    expect(doc).toContain("rapport.zip");
    expect(doc.match(/"type":"link"/g)?.length).toBe(1);
    expect(doc).toContain("https://example.com/plan");
    editor?.destroy();
    editor = new Editor({
      extensions: seuilExtensions({ profile: "long", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
      content: "<p></p>",
    });
    editor.commands.insertContent("Voir rapport.zip et site.name puis {{site.name}} ");
    expect(JSON.stringify(editor.getJSON())).not.toContain('"link"');
    // Règle de collage du lien (toujours active) : rejouée sur du texte collé, elle ne relie que l'adresse complète.
    const rule = editor.extensionManager.extensions.find((e) => e.name === "link");
    const shouldAutoLink = (rule?.options as { shouldAutoLink: (u: string) => boolean }).shouldAutoLink;
    expect(["rapport.zip", "site.name", "example.com"].map(shouldAutoLink)).toEqual([false, false, false]);
    expect(["https://example.com/plan", "mailto:accueil@example.com"].map(shouldAutoLink)).toEqual([
      true,
      true,
    ]);
  });
});

describe("contrôle du code de a9999f5e (19h57)", () => {
  it("collage interne reconnu à la marque de ProseMirror, externe nettoyé", () => {
    expect(isInternalPaste('<p data-pm-slice="1 1 []">x</p>')).toBe(true);
    expect(isInternalPaste(word)).toBe(false);
  });

  it("images téléversées seulement pour un presse-papiers d'images seules", () => {
    const file = new File([new Uint8Array([1])], "image.png", { type: "image/png" });
    const clipboard = (html: string, plain: string) =>
      ({
        getData: (t: string) => (t === "text/html" ? html : t === "text/plain" ? plain : ""),
        files: [file],
      }) as unknown as DataTransfer;
    expect(pastedImageFiles(clipboard("", ""))).toEqual([file]);
    expect(pastedImageFiles(clipboard("<p>Texte</p>", "Texte"))).toEqual([]);
    expect(pastedImageFiles(clipboard("", "Texte"))).toEqual([]);
  });

  it("M5 tranché : une adresse écrite en entier devient un lien à la frappe, un mot nu jamais", () => {
    editor = new Editor({
      extensions: seuilExtensions({ profile: "long", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
      content: "<p></p>",
    });
    const typed =
      "Voir https://example.com/plan et mailto:accueil@acme.example et rapport.zip, site.name, accueil@acme.ch ";
    for (const ch of typed) editor.commands.insertContent(ch);
    const json = JSON.stringify(editor.getJSON());
    expect(json.match(/"type":"link"/g)?.length).toBe(2);
    expect(json).toContain('"href":"https://example.com/plan"');
    expect(json).toContain('"href":"mailto:accueil@acme.example"'); // regeste de e8f3d51d : mailto: écrit en entier
  });

  it("numérotation a), i. ramenée à 1, 2, 3 : dite", () => {
    expect(cleanPaste('<ol type="a"><li>Un</li><li>Deux</li></ol>').report.numbering).toBe(1);
    expect(cleanPaste("<ol><li>Un</li></ol>").report.numbering).toBe(0);
    // Regeste de e8f3d51d : deux listes (a) et i. imbriquée) = 2, pas 1 ; une liste Word a) de 3 éléments = 1, pas 3.
    const nested = '<ol type="a"><li>Un<ol type="i"><li>Sous</li></ol></li><li>Deux</li></ol>';
    expect(cleanPaste(nested).report.numbering).toBe(2);
    const wordItem = (marker: string, text: string) =>
      `<p class=MsoListParagraph style='mso-list:l0 level1 lfo1'><span style='mso-list:Ignore'>${marker}<span>&nbsp;&nbsp;</span></span>${text}</p>`;
    const word = `<html><body>${wordItem("a)", "Un")}${wordItem("b)", "Deux")}${wordItem("c)", "Trois")}</body></html>`;
    expect(cleanPaste(word).report.numbering).toBe(1);
  });
});

describe("revue de e8f3d51d (c5) : figure collée forgée", () => {
  const sha = "a".repeat(64);
  const id = "01a23872-a377-79e8-8816-0b60275fa4f1";
  const images = (html: string) => {
    editor = new Editor({
      extensions: seuilExtensions({ profile: "long", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
      content: html,
    });
    return (editor.getJSON().content ?? []).filter((n) => n.type === "image");
  };

  it("un identifiant qui n'est pas un UUID ne fait pas d'image (aucune adresse construite)", () => {
    expect(
      images(`<figure data-asset="../../admin/roles?x=" data-sha256="${sha}"><img alt=""></figure>`),
    ).toEqual([]);
    expect(images(`<figure data-asset="${id}/../x" data-sha256="${sha}"><img alt=""></figure>`)).toEqual([]);
    expect(
      images(`<figure data-asset="${id}" data-sha256="pas-une-empreinte"><img alt=""></figure>`),
    ).toEqual([]);
  });

  it("l'image de l'éditeur (UUID + empreinte) est gardée, et son adresse est celle de l'éditeur seulement", () => {
    expect(images(`<figure data-asset="${id}" data-sha256="${sha}"><img alt="Plan"></figure>`)).toHaveLength(
      1,
    );
    expect(assetUrl(id)).toBe(`/app/admin/rich_text/assets/${id}`);
    expect(assetUrl("../x")).toBe("");
  });
});

// Exigences couvertes : V2 point 15 (CSP intacte au collage) ; défaut du 08/12 (rich_text_paste_csp_spec.rb).
describe("neutralize : aucun attribut style ni on… lu par le navigateur", () => {
  it("renomme style dans les balises, jamais dans le texte ; retire les on…", () => {
    const out = neutralize(
      `<p style="color:red" onclick="x()">Le mot style="x" et onload=1 restent.</p><img src=a.png onerror=alert(1) STYLE='a:b'>`,
    );
    expect(out).toBe(
      `<p data-rt-style="color:red">Le mot style="x" et onload=1 restent.</p><img src=a.png data-rt-style='a:b'>`,
    );
  });

  it("la mise en forme est la même qu'avant : couleur, gras, alignement, liste Word", () => {
    const { html } = cleanPaste(
      `<p style="text-align:center"><span style="font-weight:700;color:#b91c1c">Rouge</span></p>`,
    );
    expect(html).toMatch(
      /<p class="rt-al-center"><strong><span class="rt-c-red[^"]*">Rouge<\/span><\/strong><\/p>|<p class="rt-al-center"><span class="rt-c-red[^"]*"><strong>Rouge<\/strong><\/span><\/p>/,
    );
    expect(html).not.toMatch(/style=/);
  });
});
