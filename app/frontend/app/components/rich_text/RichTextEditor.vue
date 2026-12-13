<script setup lang="ts">
// Éditeur de contenu riche « type Word » (V2 point 15, ADR-0030 §6) : ruban par familles, styles nommés, polices,
// tailles, couleurs lisibles (palette fermée), alignements, listes, tableaux, images, liens, données insérables
// (pastilles), saut de page, annuler/rétablir, import PDF. Ce qu'on voit est ce qui sera affiché : mêmes classes que le
// rendu serveur (rich_text.css). Aucun attribut style n'est écrit (CSP).
import { computed, nextTick, onBeforeUnmount, onMounted, onUpdated, ref, shallowRef, watch } from "vue";
import { useI18n } from "vue-i18n";
import { EditorContent, useEditor } from "@tiptap/vue-3";
import { seuilExtensions } from "@/lib/rich_text/extensions";
import { charLimit, typedLength } from "@/lib/rich_text/char_limit";
import { contrastRatio, formatRatio } from "@/lib/contrast";
import {
  allows,
  blockAttrsAllowed,
  styleAllowed,
  contextVariables,
  emptyDoc,
  importsPdf,
  richTextSchema,
  variableSample,
  type Profile,
  type RichDoc,
} from "@/lib/rich_text/schema";
import { MAX_IMAGE_BYTES, imageRefusalKey, uploadRichImage } from "@/lib/rich_text/assets";
import { ApiError, errorMessage } from "@/lib/api";
import FileInput from "@/components/FileInput.vue";
import PdfImportDialog from "./PdfImportDialog.vue";
import type { PDFDocumentProxy } from "pdfjs-dist";
import type { Reconstruction } from "@/lib/pdf_import/model";
import { cleanPaste, isInternalPaste, pastedImageFiles, type PasteReport } from "@/lib/rich_text/paste";

const props = withDefaults(
  defineProps<{
    modelValue: RichDoc | null;
    profile: Profile;
    context: string;
    label: string;
    id: string;
    lang?: string;
    // Refus du serveur pour ce champ (revue de code sm-m2, Axionyx 08/12 09h18) : aria-invalid et aria-describedby vers le
    // message, posés tant que le refus vaut, retirés ensuite (WCAG 3.3.1, 1.3.1).
    invalid?: boolean;
    describedBy?: string | null;
    placeholder?: string;
    smartBlocks?: string[];
    showSamples?: boolean;
    // Import PDF (V2 point 16, M12) : présent dans les éditeurs Long, E-mail ET Court ; seul l'éditeur de la
    // réconciliation elle-même s'en passe. Sans valeur passée : importsPdf(profile), jamais pour « layout » (ip-m1).
    importable?: boolean;
    // Bloc « Texte » de l'accueil : plafond de caractères tapés, compteur et refus à la frappe ;
    // fond RÉEL de la zone (mesuré par la tablette simulée) : couleurs sous 3:1 désactivées, avec leur raison.
    maxChars?: number;
    ground?: string | null;
  }>(),
  {
    lang: "fr",
    placeholder: "",
    smartBlocks: () => [],
    showSamples: false,
    importable: undefined,
    maxChars: undefined,
    ground: null,
    invalid: false,
    describedBy: null,
  },
);
const emit = defineEmits<{
  (e: "update:modelValue", value: RichDoc): void;
  // Le PDF a été repris (après « Remplacer » ou « Insérer ici ») : la langue du champ, pour qui veut le savoir.
  (e: "import-pdf", locale: string): void;
}>();
const { t } = useI18n();

const variables = computed(() => contextVariables(props.context));
const canImport = computed(() => props.importable ?? importsPdf(props.profile));
const colors = Object.keys(richTextSchema.colors);
const MIN_COLOR_CONTRAST = 3;
const colorHex = (key: string) => (richTextSchema.colors as Record<string, string>)[key];
// Contraste d'une couleur de la palette sur le fond de la zone, null sans fond connu.
function colorRatio(key: string): number | null {
  return props.ground ? contrastRatio(colorHex(key), props.ground) : null;
}
function illegible(key: string): boolean {
  const ratio = colorRatio(key);
  return ratio !== null && ratio < MIN_COLOR_CONTRAST;
}
const typed = ref(0);
// Collage refusé par le plafond : nombre de caractères qu'il aurait fait ; effacé à la frappe suivante.
const pasteRefused = ref<number | null>(null);
const highlights = Object.keys(richTextSchema.highlights);
// Nom lisible d'une couleur de la palette (« rouge foncé ») pour les lecteurs d'écran.
function colorName(key: string): string {
  const [hue, shade] = key.split("-");
  const name = t(`app.rich_text.hues.${hue}`);
  return shade ? t(`app.rich_text.shades.${hue === "gray" ? `gray_${shade}` : shade}`, { name }) : name;
}
const fonts = Object.keys(richTextSchema.fonts);
const sizes = Object.keys(richTextSchema.sizes);
const can = (type: string) => allows(props.profile, type);
// Profil « layout » (bloc Texte de l'accueil) : ni police, ni taille, ni alignement, ni retrait (props du bloc).
const canStyle = (attr: string) => styleAllowed(props.profile, attr);
const canBlockAttrs = blockAttrsAllowed(props.profile);
// Lignes [x, largeur] des pictogrammes d'alignement : à gauche, centré, à droite, justifié.
const ALIGN_LINES: Record<string, [number, number][]> = {
  left: [
    [0, 18],
    [0, 11],
    [0, 18],
    [0, 8],
  ],
  center: [
    [0, 18],
    [3.5, 11],
    [0, 18],
    [5, 8],
  ],
  right: [
    [0, 18],
    [7, 11],
    [0, 18],
    [10, 8],
  ],
  justify: [
    [0, 18],
    [0, 18],
    [0, 18],
    [0, 18],
  ],
};

function variableLabel(key: string): string {
  if (props.showSamples) return variableSample(key);
  return t(`app.rich_text.variables.${key.replace(".", "_")}`);
}
function smartBlockLabel(kind: string): string {
  return t(`app.rich_text.smart_blocks.${kind}`);
}

const imageSelected = ref(false); // tenu par onTransaction, ci-dessous
function ariaRefusal(): Record<string, string> {
  return props.invalid && props.describedBy
    ? { "aria-invalid": "true", "aria-describedby": props.describedBy }
    : {};
}
const editor = useEditor({
  content: props.modelValue ?? emptyDoc(),
  injectCSS: false,
  extensions: [
    ...seuilExtensions({
      profile: props.profile,
      placeholder: props.placeholder,
      variableLabel,
      smartBlockLabel,
    }),
    ...(props.maxChars ? [charLimit(props.maxChars, (count) => (pasteRefused.value = count))] : []),
  ],
  editorProps: {
    attributes: {
      class: "rt rt-editor-surface",
      id: props.id,
      lang: props.lang,
      role: "textbox",
      "aria-multiline": "true",
      "aria-label": props.label,
      ...ariaRefusal(),
    },
    transformPastedHTML: (html: string) => {
      if (isInternalPaste(html)) {
        pasteNote.value = null;
        return html;
      }
      const { html: clean, report } = cleanPaste(html);
      pasteNote.value = pasteSummary(report);
      return clean;
    },
    handleKeyDown: () => {
      pasteRefused.value = null;
      return false;
    },
    // Image collée en FICHIER (capture d'écran, image copiée) : téléversée comme par « Image » (jamais un lien externe).
    handlePaste: (_view, event) => {
      const files = pastedImageFiles(event.clipboardData);
      if (!files.length || !can("image")) return false;
      void insertImageFiles(files);
      return true;
    },
    // Fichier glissé depuis le bureau (l6, Axionyx 03h35) : sans cela le navigateur l'ouvrait et quittait la page, texte
    // non enregistré perdu. Une image suit le chemin du collage (même filtre, même téléversement contrôlé par le
    // serveur), au point de dépôt ; tout autre fichier est refusé avec un message, et la page reste.
    handleDrop: (view, event, _slice, moved) => {
      const files = Array.from(event.dataTransfer?.files ?? []);
      if (moved || !files.length) return false; // déplacement interne ou contenu HTML : ProseMirror s'en charge
      event.preventDefault();
      const images = can("image") ? files.filter((file) => file.type.startsWith("image/")) : [];
      const refused = files.length - images.length;
      const at = view.posAtCoords({ left: event.clientX, top: event.clientY });
      if (images.length && at) editor.value?.commands.setTextSelection(at.pos);
      void insertImageFiles(images).then(() => {
        if (refused) imageError.value = t("app.rich_text.drop_refused");
      });
      return true;
    },
  },
  onCreate: ({ editor: e }) => (typed.value = typedLength(e.state.doc)),
  onUpdate: ({ editor: e }) => {
    typed.value = typedLength(e.state.doc);
    emit("update:modelValue", e.getJSON() as RichDoc);
  },
  // Barre de l'image : suit CHAQUE transaction (sélection comprise). Un computed sur isActive restait périmé : la barre
  // restait affichée, sélection déjà dans le texte, le Tab y entrait, puis le rendu suivant la retirait et le focus
  // tombait sur la page (banc d'Axionyx du 08/12, diagnostic : sélection texte, barre encore montée).
  onTransaction: ({ editor: e }) => {
    imageSelected.value = e.isActive("image");
  },
});

watch(
  () => props.modelValue,
  (value) => {
    const e = editor.value;
    if (!e || !value) return;
    if (JSON.stringify(e.getJSON()) !== JSON.stringify(value))
      e.commands.setContent(value, { emitUpdate: false });
  },
);
// Les pastilles changent de libellé (exemple / nom de la donnée) sans toucher au document.
watch(
  () => props.showSamples,
  () => editor.value?.view.dispatch(editor.value.state.tr.setMeta("seuil-relabel", true)),
);
onBeforeUnmount(() => editor.value?.destroy());

// Fichier lâché HORS du texte, ailleurs sur la page de l'éditeur (l8, Axionyx 03h44) : le navigateur l'ouvrirait et
// quitterait la page. On l'en empêche partout, sauf dans un éditeur (handleDrop ci-dessus) et sur un vrai champ
// fichier (import Markdown, document), qui gardent leur dépôt.
function carriesFiles(event: DragEvent) {
  return Array.from(event.dataTransfer?.types ?? []).includes("Files");
}
function keepsOwnDrop(target: EventTarget | null) {
  return target instanceof Element && !!target.closest(".ProseMirror, input[type=file]");
}
function blockStrayFile(event: DragEvent) {
  if (!carriesFiles(event) || keepsOwnDrop(event.target)) return;
  event.preventDefault();
  if (event.dataTransfer) event.dataTransfer.dropEffect = "none";
}
onMounted(() => {
  window.addEventListener("dragover", blockStrayFile);
  window.addEventListener("drop", blockStrayFile);
});
onBeforeUnmount(() => {
  window.removeEventListener("dragover", blockStrayFile);
  window.removeEventListener("drop", blockStrayFile);
});

// Collage depuis Word ou une page web (lib/rich_text/paste.ts) : vraies listes, mise en forme ramenée au schéma, et
// une note qui dit ce qui a changé ou n'a pas été repris (geste réel du 02/12, M4 : jamais de perte silencieuse).
const pasteNote = ref<string | null>(null);
function pasteSummary(r: PasteReport): string | null {
  const parts: string[] = [];
  if (r.lists) parts.push(t("app.rich_text.paste.lists", { count: r.lists }, r.lists));
  if (r.numbering) parts.push(t("app.rich_text.paste.numbering", { count: r.numbering }, r.numbering));
  if (r.colors) parts.push(t("app.rich_text.paste.colors", { count: r.colors }, r.colors));
  if (r.sizes) parts.push(t("app.rich_text.paste.sizes", { count: r.sizes }, r.sizes));
  if (r.fonts) parts.push(t("app.rich_text.paste.fonts", { count: r.fonts }, r.fonts));
  if (r.images) parts.push(t("app.rich_text.paste.images", { count: r.images }, r.images));
  if (r.links) parts.push(t("app.rich_text.paste.links", { count: r.links }, r.links));
  if (r.layout) parts.push(t("app.rich_text.paste.layout", { count: r.layout }, r.layout));
  if (!parts.length) return null;
  return `${t(r.word ? "app.rich_text.paste.from_word" : "app.rich_text.paste.from_web")} ${parts.join(" ; ")}.`;
}

const style = computed({
  get() {
    const e = editor.value;
    if (!e) return "paragraph";
    for (const level of [1, 2, 3]) if (e.isActive("heading", { level })) return `h${level}`;
    if (e.isActive("blockquote")) return "quote";
    return "paragraph";
  },
  set(value: string) {
    const c = editor.value?.chain().focus();
    if (!c) return;
    if (value.startsWith("h")) c.setHeading({ level: Number(value.slice(1)) as 1 | 2 | 3 }).run();
    else if (value === "quote") c.setParagraph().setBlockquote().run();
    else c.setParagraph().unsetBlockquote().run();
  },
});
const current = (attr: "color" | "font" | "size") =>
  computed(() => (editor.value?.getAttributes("textStyle")[attr] as string | null) ?? "");
const currentFont = current("font");
const currentSize = current("size");
const currentColor = current("color");

function setStyle(attr: "color" | "font" | "size", value: string) {
  editor.value
    ?.chain()
    .focus()
    .setStyle({ [attr]: value || null })
    .run();
}
const openMenu = ref<"" | "color" | "highlight" | "table" | "data" | "blocks" | "link">("");
function toggle(menu: typeof openMenu.value) {
  openMenu.value = openMenu.value === menu ? "" : menu;
}
function closeMenus(event: KeyboardEvent) {
  if (event.key === "Escape" && openMenu.value) {
    openMenu.value = "";
    event.stopPropagation();
  }
}

const linkHref = ref("");
function openLink() {
  linkHref.value = (editor.value?.getAttributes("link").href as string) ?? "";
  toggle("link");
}
function applyLink() {
  const href = linkHref.value.trim();
  const c = editor.value?.chain().focus().extendMarkRange("link");
  if (!c) return;
  if (!href) c.unsetLink().run();
  else if (/^(https?:\/\/|mailto:)/i.test(href)) c.setLink({ href }).run();
  openMenu.value = "";
}

const tableHover = ref<[number, number]>([0, 0]);
function insertTable(rows: number, cols: number) {
  editor.value?.chain().focus().insertTable({ rows, cols, withHeaderRow: true }).run();
  openMenu.value = "";
}
const inTable = computed(() => editor.value?.isActive("table") ?? false);

// Choix d'une image : par le composant maison FileInput (§7.5, contrôles natifs dans la langue de l'interface ; CI de
// eb7dba93), dans un conteneur masqué ; le bouton « Image » de la barre ouvre son champ natif.
const imageFile = ref<{ input: HTMLInputElement | null; clear: () => void } | null>(null);
function chooseImage() {
  imageFile.value?.input?.click();
}
const imageError = ref<string | null>(null);

// Import PDF (V2 point 16, plan §3.6) : lecture dans le navigateur (pdf.js chargé à la demande, dans son Worker), refus
// clairs, puis écran de réconciliation ; le document n'est changé qu'à « Remplacer » ou « Insérer ici ».
const pdfFile = ref<{ input: HTMLInputElement | null; clear: () => void } | null>(null);
const pdfBusy = ref(false);
const pdfError = ref<string | null>(null);
// shallowRef : le document pdf.js (champs privés) n'est jamais rendu réactif en profondeur.
const pdfImport = shallowRef<{
  pdf: PDFDocumentProxy;
  result: Reconstruction;
  doc: RichDoc;
  missing: number;
  name: string;
} | null>(null);
function choosePdf() {
  pdfError.value = null;
  pdfFile.value?.input?.click();
}
async function onPdf(event: Event) {
  const file = (event.target as HTMLInputElement).files?.[0];
  pdfFile.value?.clear();
  if (!file) return;
  pdfBusy.value = true;
  pdfError.value = null;
  try {
    const [{ importPdf, imageBlob }, { toDoc, placeImages, imageMarks }] = await Promise.all([
      import("@/lib/pdf_import/index"),
      import("@/lib/pdf_import/document"),
    ]);
    const { doc: pdf, result } = await importPdf(file);
    const raw = toDoc(result.html, props.profile);
    // Images : téléversées comme par « Image » (contrôle et réencodage par le serveur) ; une image refusée est dite.
    const assets: ({ asset: string; sha256: string } | null)[] = [];
    if (can("image")) {
      for (const index of imageMarks(raw)) {
        const image = result.images[index];
        const page = image ? pageOf(result, index) : 0;
        const blob = image && page ? await imageBlob(pdf, image, page) : null;
        assets[index] =
          blob && blob.size <= MAX_IMAGE_BYTES
            ? await uploadRichImage(blob, `pdf-${index + 1}.png`).catch(() => null)
            : null;
      }
    }
    const { doc, missing } = placeImages(raw, props.profile, assets, result.imageLayouts);
    pdfImport.value = { pdf, result, doc, missing, name: file.name };
  } catch (e) {
    const code = (e as { code?: string }).code;
    pdfError.value = t(
      `app.rich_text.pdf.errors.${code && PDF_ERRORS.includes(code) ? code : "unreadable_file"}`,
    );
  } finally {
    pdfBusy.value = false;
  }
}
const PDF_ERRORS = [
  "too_large",
  "too_many_pages",
  "timeout",
  "scanned",
  "no_text",
  "no_unicode",
  "unreadable_file",
  "password",
  "damaged",
];
// Page d'une image : rang de l'image dans l'ordre des pages (layout.ts les range page après page).
function pageOf(result: Reconstruction, index: number): number {
  return result.imagePages[index] ?? 1;
}
function applyPdf({ doc, mode }: { doc: RichDoc; mode: "replace" | "insert" }) {
  const e = editor.value;
  if (e) {
    if (mode === "replace") e.chain().focus().setContent(doc, { emitUpdate: true }).run();
    else e.chain().focus().insertContent(doc.content).run();
  }
  closePdf();
  emit("import-pdf", props.lang);
}
const pdfButton = ref<HTMLButtonElement | null>(null);
function closePdf() {
  void pdfImport.value?.pdf.loadingTask.destroy(); // arrête aussi le Worker de pdf.js
  pdfImport.value = null;
}
// « Annuler » ou Échap : le focus revient au bouton « Importer un PDF » (WCAG 2.4.3), pas au haut de la page.
function cancelPdf() {
  closePdf();
  void nextTick(() => pdfButton.value?.focus());
}
onBeforeUnmount(closePdf);

async function onImage(event: Event) {
  const file = (event.target as HTMLInputElement).files?.[0];
  imageFile.value?.clear(); // rechoisir la même image redonne un « change »
  if (file) await insertImageFile(file);
}
// Une à une, dans l'ordre : chaque image va après la précédente (le curseur la suit, l5).
async function insertImageFiles(files: File[]) {
  for (const file of files) await insertImageFile(file);
}
async function insertImageFile(file: File) {
  imageError.value = null;
  if (file.size > MAX_IMAGE_BYTES) {
    imageError.value = t("app.rich_text.errors.image_too_large"); // sans requête : refusé avant l'envoi
    return;
  }
  try {
    const asset = await uploadRichImage(file);
    editor.value
      ?.chain()
      .focus()
      .insertRichImage({ ...asset, alt: file.name.replace(/\.[^.]+$/, "") })
      .run();
  } catch (e) {
    // Jamais un code technique (« HTTP 422 ») à l'écran (geste du 03/12, l9) : fichier refusé par le serveur = message clair.
    // Et chaque refus dit sa vraie raison (trop lourde, trop grande, pas une image : l10).
    imageError.value =
      e instanceof ApiError && e.status !== 403
        ? t(imageRefusalKey(e))
        : errorMessage(e, t("app.rich_text.errors.image_upload"), t("app.forbidden"));
  }
}

// Barre de l'image démontée alors que le focus est dedans (l'image n'est plus sélectionnée, par exemple pendant un Tab) :
// le navigateur rendrait le focus au <body> sans rien dire (qualification d'Axionyx du 08/12, 1 à 2 fois sur 20 au
// clavier). Vérifié AVANT la mise à jour du DOM (flush « pre »), le focus est rendu à l'éditeur juste après (WCAG 2.4.3).
// Refus posé ou levé après le montage : attributs de la surface d'édition mis à jour (ProseMirror les gère par editorProps).
watch(
  () => [props.invalid, props.describedBy],
  () => {
    const e = editor.value;
    if (!e) return;
    const attributes = { ...(e.options.editorProps.attributes as Record<string, string>) };
    delete attributes["aria-invalid"];
    delete attributes["aria-describedby"];
    e.setOptions({
      editorProps: { ...e.options.editorProps, attributes: { ...attributes, ...ariaRefusal() } },
    });
  },
);
const contextbar = ref<HTMLElement | null>(null);
watch(
  imageSelected,
  (selected) => {
    if (selected || !contextbar.value?.contains(document.activeElement)) return;
    void nextTick(() => editor.value?.commands.focus());
  },
  { flush: "pre" },
);
function setImage(attrs: Record<string, unknown>) {
  editor.value?.chain().focus().updateAttributes("image", attrs).run();
}

// Ruban accessible (WAI-ARIA « toolbar ») : UN seul arrêt Tab, les flèches, Début et Fin parcourent les commandes.
const ribbon = ref<HTMLElement | null>(null);
function ribbonItems(bar: HTMLElement) {
  return Array.from(
    bar.querySelectorAll<HTMLElement>("button:not([disabled]), select:not([disabled])"),
  ).filter((el) => !el.closest(".rt-popover"));
}
// L'entrée du ruban : la dernière commande utilisée, sinon la première active (Annuler est inactif sans historique).
function ensureEntry() {
  const bar = ribbon.value;
  if (!bar) return;
  const items = ribbonItems(bar);
  if (items.some((el) => el.tabIndex === 0)) return;
  items.forEach((el, i) => (el.tabIndex = i === 0 ? 0 : -1));
}
function remember(event: FocusEvent) {
  const bar = ribbon.value;
  const target = event.target as HTMLElement;
  if (!bar || !ribbonItems(bar).includes(target)) return;
  ribbonItems(bar).forEach((el) => (el.tabIndex = el === target ? 0 : -1));
}
onMounted(() => nextTick(ensureEntry));
onUpdated(ensureEntry);
function roving(event: KeyboardEvent) {
  if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key)) return;
  const bar = event.currentTarget as HTMLElement;
  const items = ribbonItems(bar);
  const index = items.indexOf(document.activeElement as HTMLElement);
  if (index < 0) return;
  event.preventDefault();
  const next =
    event.key === "Home"
      ? 0
      : event.key === "End"
        ? items.length - 1
        : (index + (event.key === "ArrowRight" ? 1 : -1) + items.length) % items.length;
  items.forEach((el, i) => (el.tabIndex = i === next ? 0 : -1));
  items[next]?.focus();
}

const active = (name: string, attrs?: Record<string, unknown>) =>
  editor.value?.isActive(name, attrs) ?? false;
</script>

<template>
  <div class="rt-editor" :data-profile="profile" @keydown="closeMenus">
    <div
      ref="ribbon"
      class="rt-ribbon"
      role="toolbar"
      :aria-label="t('app.rich_text.ribbon', { label })"
      :aria-controls="id"
      @keydown="roving"
      @focusin="remember"
    >
      <div class="rt-group" role="group" :aria-label="t('app.rich_text.groups.history')">
        <button
          type="button"
          class="rt-tool"
          tabindex="-1"
          :title="t('app.rich_text.undo')"
          :aria-label="t('app.rich_text.undo')"
          :disabled="!editor?.can().undo()"
          @click="editor?.chain().focus().undo().run()"
        >
          <span aria-hidden="true">↶</span>
        </button>
        <button
          type="button"
          class="rt-tool"
          tabindex="-1"
          :title="t('app.rich_text.redo')"
          :aria-label="t('app.rich_text.redo')"
          :disabled="!editor?.can().redo()"
          @click="editor?.chain().focus().redo().run()"
        >
          <span aria-hidden="true">↷</span>
        </button>
      </div>
      <div class="rt-group" role="group" :aria-label="t('app.rich_text.groups.font')">
        <select
          v-if="can('heading')"
          v-model="style"
          class="rt-select"
          tabindex="-1"
          :aria-label="t('app.rich_text.style')"
        >
          <option value="paragraph">{{ t("app.rich_text.styles.paragraph") }}</option>
          <option value="h1">{{ t("app.rich_text.styles.h1") }}</option>
          <option value="h2">{{ t("app.rich_text.styles.h2") }}</option>
          <option value="h3">{{ t("app.rich_text.styles.h3") }}</option>
          <option v-if="can('blockquote')" value="quote">{{ t("app.rich_text.styles.quote") }}</option>
        </select>
        <select
          v-if="canStyle('font')"
          class="rt-select"
          tabindex="-1"
          :value="currentFont"
          :aria-label="t('app.rich_text.font')"
          @change="setStyle('font', ($event.target as HTMLSelectElement).value)"
        >
          <option value="">{{ t("app.rich_text.default_font") }}</option>
          <option v-for="f in fonts" :key="f" :value="f">{{ richTextSchema.fonts[f]?.label }}</option>
        </select>
        <select
          v-if="canStyle('size')"
          class="rt-select rt-select--narrow"
          tabindex="-1"
          :value="currentSize"
          :aria-label="t('app.rich_text.size')"
          @change="setStyle('size', ($event.target as HTMLSelectElement).value)"
        >
          <option value="">{{ t("app.rich_text.default_size") }}</option>
          <option v-for="s in sizes" :key="s" :value="s">{{ richTextSchema.sizes[s] }}</option>
        </select>
        <button
          type="button"
          class="rt-tool rt-b"
          tabindex="-1"
          :aria-pressed="active('bold')"
          :title="t('app.rich_text.bold')"
          :aria-label="t('app.rich_text.bold')"
          @click="editor?.chain().focus().toggleBold().run()"
        >
          <span aria-hidden="true">G</span>
        </button>
        <button
          type="button"
          class="rt-tool rt-i"
          tabindex="-1"
          :aria-pressed="active('italic')"
          :title="t('app.rich_text.italic')"
          :aria-label="t('app.rich_text.italic')"
          @click="editor?.chain().focus().toggleItalic().run()"
        >
          <span aria-hidden="true">I</span>
        </button>
        <button
          type="button"
          class="rt-tool rt-u"
          tabindex="-1"
          :aria-pressed="active('underline')"
          :title="t('app.rich_text.underline')"
          :aria-label="t('app.rich_text.underline')"
          @click="editor?.chain().focus().toggleUnderline().run()"
        >
          <span aria-hidden="true">S</span>
        </button>
        <button
          v-if="can('strike')"
          type="button"
          class="rt-tool rt-s"
          tabindex="-1"
          :aria-pressed="active('strike')"
          :title="t('app.rich_text.strike')"
          :aria-label="t('app.rich_text.strike')"
          @click="editor?.chain().focus().toggleStrike().run()"
        >
          <svg
            aria-hidden="true"
            viewBox="0 0 20 20"
            width="18"
            height="18"
            fill="none"
            stroke="currentColor"
            stroke-width="1.8"
            stroke-linecap="round"
          >
            <path d="M6 6.5c0-1.7 1.6-2.5 4-2.5s4 .8 4 2.3M14 13.5c0 1.7-1.6 2.5-4 2.5s-4-.8-4-2.3M3 10h14" />
          </svg>
        </button>
        <span v-if="canStyle('color')" class="rt-menu-anchor">
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :aria-expanded="openMenu === 'color'"
            :title="t('app.rich_text.color')"
            :aria-label="t('app.rich_text.color')"
            @click="toggle('color')"
          >
            <span aria-hidden="true"
              >A<span class="rt-swatch-line" :class="currentColor ? `rt-bg-c-${currentColor}` : ''"
            /></span>
          </button>
          <div
            v-if="openMenu === 'color'"
            class="rt-popover"
            role="dialog"
            :aria-label="t('app.rich_text.color')"
          >
            <p class="rt-popover-note">{{ t("app.rich_text.readable_colors") }}</p>
            <div class="rt-palette">
              <button
                type="button"
                class="rt-swatch rt-swatch--none"
                :aria-label="t('app.rich_text.automatic')"
                @click="
                  setStyle('color', '');
                  openMenu = '';
                "
              >
                ∅
              </button>
              <button
                v-for="c in colors"
                :key="c"
                type="button"
                class="rt-swatch"
                :class="`rt-bg-c-${c}`"
                :disabled="illegible(c)"
                :data-color="c"
                :title="
                  illegible(c)
                    ? t('app.rich_text.color_illegible', {
                        ratio: formatRatio(colorRatio(c) ?? 0, lang),
                        minimum: formatRatio(MIN_COLOR_CONTRAST, lang),
                      })
                    : undefined
                "
                :aria-label="
                  illegible(c)
                    ? `${t('app.rich_text.color_named', { name: colorName(c) })} : ${t(
                        'app.rich_text.color_illegible',
                        {
                          ratio: formatRatio(colorRatio(c) ?? 0, lang),
                          minimum: formatRatio(MIN_COLOR_CONTRAST, lang),
                        },
                      )}`
                    : t('app.rich_text.color_named', { name: colorName(c) })
                "
                :aria-pressed="currentColor === c"
                @click="
                  setStyle('color', c);
                  openMenu = '';
                "
              />
            </div>
          </div>
        </span>
        <span v-if="can('highlight')" class="rt-menu-anchor">
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :aria-expanded="openMenu === 'highlight'"
            :title="t('app.rich_text.highlight')"
            :aria-label="t('app.rich_text.highlight')"
            @click="toggle('highlight')"
          >
            <span aria-hidden="true">▮</span>
          </button>
          <div
            v-if="openMenu === 'highlight'"
            class="rt-popover"
            role="dialog"
            :aria-label="t('app.rich_text.highlight')"
          >
            <div class="rt-palette">
              <button
                type="button"
                class="rt-swatch rt-swatch--none"
                :aria-label="t('app.rich_text.no_highlight')"
                @click="
                  editor?.chain().focus().setHighlightColor(null).run();
                  openMenu = '';
                "
              >
                ∅
              </button>
              <button
                v-for="h in highlights"
                :key="h"
                type="button"
                class="rt-swatch"
                :class="`rt-hl-${h}`"
                :aria-label="t('app.rich_text.highlight_named', { name: t(`app.rich_text.highlights.${h}`) })"
                @click="
                  editor?.chain().focus().setHighlightColor(h).run();
                  openMenu = '';
                "
              />
            </div>
          </div>
        </span>
      </div>
      <div
        v-if="canBlockAttrs"
        class="rt-group"
        role="group"
        :aria-label="t('app.rich_text.groups.paragraph')"
      >
        <button
          v-for="a in ['left', 'center', 'right', 'justify']"
          :key="a"
          type="button"
          class="rt-tool"
          tabindex="-1"
          :class="`rt-align-${a}`"
          :aria-pressed="
            active('paragraph', { textAlign: a === 'left' ? null : a }) ||
            active('heading', { textAlign: a === 'left' ? null : a })
          "
          :title="t(`app.rich_text.align.${a}`)"
          :aria-label="t(`app.rich_text.align.${a}`)"
          @click="editor?.chain().focus().setAlign(a).run()"
        >
          <!-- Pictogramme propre à chaque alignement (geste réel du 02/12, mineur : quatre « ≡ » identiques). -->
          <svg
            class="rt-icon"
            viewBox="0 0 18 14"
            width="18"
            height="14"
            aria-hidden="true"
            focusable="false"
          >
            <rect
              v-for="(line, i) in ALIGN_LINES[a]"
              :key="i"
              :x="line[0]"
              :y="i * 4"
              :width="line[1]"
              height="2"
              rx="1"
              fill="currentColor"
            />
          </svg>
        </button>
        <template v-if="can('bulletList')">
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :aria-pressed="active('bulletList')"
            :title="t('app.rich_text.bullets')"
            :aria-label="t('app.rich_text.bullets')"
            @click="editor?.chain().focus().toggleBulletList().run()"
          >
            <span aria-hidden="true">•</span>
          </button>
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :aria-pressed="active('orderedList')"
            :title="t('app.rich_text.numbers')"
            :aria-label="t('app.rich_text.numbers')"
            @click="editor?.chain().focus().toggleOrderedList().run()"
          >
            <svg
              aria-hidden="true"
              viewBox="0 0 20 20"
              width="18"
              height="18"
              fill="none"
              stroke="currentColor"
              stroke-width="1.8"
              stroke-linecap="round"
            >
              <path
                d="M3 4.5h1.5V9M3 9h3M8.5 5.5H17M8.5 10H17M8.5 14.5H17M3 12.5c.4-.6 1-.9 1.6-.9.8 0 1.4.5 1.4 1.2 0 1-1.5 1.6-3 3.2h3"
              />
            </svg>
          </button>
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :title="t('app.rich_text.outdent')"
            :aria-label="t('app.rich_text.outdent')"
            @click="
              active('listItem')
                ? editor?.chain().focus().liftListItem('listItem').run()
                : editor?.chain().focus().outdent().run()
            "
          >
            <span aria-hidden="true">⇤</span>
          </button>
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :title="t('app.rich_text.indent')"
            :aria-label="t('app.rich_text.indent')"
            @click="
              active('listItem')
                ? editor?.chain().focus().sinkListItem('listItem').run()
                : editor?.chain().focus().indent().run()
            "
          >
            <span aria-hidden="true">⇥</span>
          </button>
        </template>
      </div>
      <div class="rt-group" role="group" :aria-label="t('app.rich_text.groups.insert')">
        <span class="rt-menu-anchor">
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :aria-expanded="openMenu === 'link'"
            :aria-pressed="active('link')"
            :title="t('app.rich_text.link')"
            :aria-label="t('app.rich_text.link')"
            @click="openLink"
          >
            <span aria-hidden="true">🔗</span>
          </button>
          <form
            v-if="openMenu === 'link'"
            class="rt-popover rt-link-form"
            :aria-label="t('app.rich_text.link')"
            @submit.prevent="applyLink"
          >
            <label :for="`${id}-href`">{{ t("app.rich_text.link_address") }}</label>
            <input
              :id="`${id}-href`"
              v-model="linkHref"
              type="url"
              inputmode="url"
              placeholder="https://"
              autocomplete="off"
            />
            <button type="submit" class="button button--small">{{ t("app.rich_text.apply") }}</button>
          </form>
        </span>
        <span v-if="can('table')" class="rt-menu-anchor">
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :aria-expanded="openMenu === 'table'"
            :title="t('app.rich_text.table')"
            :aria-label="t('app.rich_text.table')"
            @click="toggle('table')"
          >
            <span aria-hidden="true">▦</span>
          </button>
          <div
            v-if="openMenu === 'table'"
            class="rt-popover"
            role="dialog"
            :aria-label="t('app.rich_text.table')"
          >
            <div class="rt-grid-picker" @mouseleave="tableHover = [0, 0]">
              <template v-for="r in 6" :key="r">
                <button
                  v-for="c in 6"
                  :key="`${r}-${c}`"
                  type="button"
                  class="rt-grid-cell"
                  :class="{ 'is-on': r <= tableHover[0] && c <= tableHover[1] }"
                  :aria-label="t('app.rich_text.table_size', { rows: r, cols: c })"
                  @mouseenter="tableHover = [r, c]"
                  @focus="tableHover = [r, c]"
                  @click="insertTable(r, c)"
                />
              </template>
            </div>
            <p class="rt-popover-note" aria-live="polite">
              {{ tableHover[0] ? `${tableHover[0]} × ${tableHover[1]}` : "" }}
            </p>
          </div>
        </span>
        <template v-if="inTable">
          <button
            type="button"
            class="rt-tool rt-tool--text"
            tabindex="-1"
            @click="editor?.chain().focus().addRowAfter().run()"
          >
            {{ t("app.rich_text.row_add") }}
          </button>
          <button
            type="button"
            class="rt-tool rt-tool--text"
            tabindex="-1"
            @click="editor?.chain().focus().addColumnAfter().run()"
          >
            {{ t("app.rich_text.col_add") }}
          </button>
          <button
            type="button"
            class="rt-tool rt-tool--text"
            tabindex="-1"
            @click="editor?.chain().focus().deleteRow().run()"
          >
            {{ t("app.rich_text.row_delete") }}
          </button>
          <button
            type="button"
            class="rt-tool rt-tool--text"
            tabindex="-1"
            @click="editor?.chain().focus().deleteColumn().run()"
          >
            {{ t("app.rich_text.col_delete") }}
          </button>
          <button
            type="button"
            class="rt-tool rt-tool--text"
            tabindex="-1"
            @click="editor?.chain().focus().deleteTable().run()"
          >
            {{ t("app.rich_text.table_delete") }}
          </button>
        </template>
        <template v-if="can('image')">
          <button
            type="button"
            class="rt-tool"
            tabindex="-1"
            :title="t('app.rich_text.image')"
            :aria-label="t('app.rich_text.image')"
            @click="chooseImage"
          >
            <span aria-hidden="true">🖼</span>
          </button>
          <span hidden data-testid="rt-image-file">
            <FileInput
              ref="imageFile"
              accept="image/png,image/jpeg"
              tabindex="-1"
              :aria-label="t('app.rich_text.image')"
              @change="onImage"
            />
          </span>
        </template>
        <button
          v-if="can('horizontalRule')"
          type="button"
          class="rt-tool"
          tabindex="-1"
          :title="t('app.rich_text.rule')"
          :aria-label="t('app.rich_text.rule')"
          @click="editor?.chain().focus().setHorizontalRule().run()"
        >
          <span aria-hidden="true">―</span>
        </button>
        <button
          v-if="can('pageBreak')"
          type="button"
          class="rt-tool rt-tool--text"
          tabindex="-1"
          @click="editor?.chain().focus().insertPageBreak().run()"
        >
          {{ t("app.rich_text.page_break") }}
        </button>
        <span v-if="variables.length" class="rt-menu-anchor">
          <button
            type="button"
            class="rt-tool rt-tool--text"
            tabindex="-1"
            :aria-expanded="openMenu === 'data'"
            @click="toggle('data')"
          >
            {{ t("app.rich_text.data") }} ▾
          </button>
          <ul
            v-if="openMenu === 'data'"
            class="rt-popover rt-menu"
            role="menu"
            :aria-label="t('app.rich_text.data')"
          >
            <li v-for="key in variables" :key="key" role="none">
              <button
                type="button"
                role="menuitem"
                @click="
                  editor?.chain().focus().insertVariable(key).run();
                  openMenu = '';
                "
              >
                {{ t(`app.rich_text.variables.${key.replace(".", "_")}`) }}
                <small>{{ variableSample(key) }}</small>
              </button>
            </li>
          </ul>
        </span>
        <span v-if="smartBlocks.length" class="rt-menu-anchor">
          <button
            type="button"
            class="rt-tool rt-tool--text"
            tabindex="-1"
            :aria-expanded="openMenu === 'blocks'"
            @click="toggle('blocks')"
          >
            {{ t("app.rich_text.blocks") }} ▾
          </button>
          <ul
            v-if="openMenu === 'blocks'"
            class="rt-popover rt-menu"
            role="menu"
            :aria-label="t('app.rich_text.blocks')"
          >
            <li v-for="kind in smartBlocks" :key="kind" role="none">
              <button
                type="button"
                role="menuitem"
                @click="
                  editor?.chain().focus().insertSmartBlock(kind).run();
                  openMenu = '';
                "
              >
                {{ smartBlockLabel(kind) }}
              </button>
            </li>
          </ul>
        </span>
        <template v-if="canImport">
          <button
            ref="pdfButton"
            type="button"
            class="rt-tool rt-tool--text rt-tool--import"
            tabindex="-1"
            data-testid="rt-import-pdf"
            :disabled="pdfBusy"
            :aria-busy="pdfBusy"
            @click="choosePdf"
          >
            {{ pdfBusy ? t("app.rich_text.pdf.reading") : t("app.rich_text.import_pdf") }}
          </button>
          <span hidden data-testid="rt-pdf-file">
            <FileInput
              ref="pdfFile"
              accept="application/pdf,.pdf"
              tabindex="-1"
              :aria-label="t('app.rich_text.import_pdf')"
              @change="onPdf"
            />
          </span>
        </template>
      </div>
    </div>
    <div
      v-if="imageSelected"
      ref="contextbar"
      class="rt-contextbar"
      role="group"
      :aria-label="t('app.rich_text.image')"
    >
      <label>
        {{ t("app.rich_text.image_width") }}
        <select
          :value="editor?.getAttributes('image').width"
          @change="setImage({ width: Number(($event.target as HTMLSelectElement).value) })"
        >
          <option v-for="w in richTextSchema.width" :key="w" :value="w">{{ w }} %</option>
        </select>
      </label>
      <label>
        {{ t("app.rich_text.image_align") }}
        <select
          :value="editor?.getAttributes('image').align"
          @change="setImage({ align: ($event.target as HTMLSelectElement).value })"
        >
          <option v-for="a in ['left', 'center', 'right']" :key="a" :value="a">
            {{ t(`app.rich_text.align.${a}`) }}
          </option>
        </select>
      </label>
      <label>
        {{ t("app.rich_text.image_alt") }}
        <input
          :value="editor?.getAttributes('image').alt"
          maxlength="200"
          @change="setImage({ alt: ($event.target as HTMLInputElement).value })"
        />
      </label>
    </div>
    <p v-if="imageError" class="flash flash--alert" role="alert">{{ imageError }}</p>
    <p v-if="pdfError" class="flash flash--alert" role="alert" data-testid="pdf-error">{{ pdfError }}</p>
    <p v-if="pdfBusy" class="flash flash--notice" role="status">{{ t("app.rich_text.pdf.reading") }}</p>
    <p v-if="pasteNote" class="flash flash--notice rt-paste-note" role="status" data-testid="paste-note">
      {{ pasteNote }}
      <button type="button" class="link" @click="pasteNote = null">
        {{ t("app.rich_text.paste.dismiss") }}
      </button>
    </p>
    <EditorContent :editor="editor" class="rt-editor-page" />
    <p class="rt-paste-refused" data-testid="rt-paste-refused" aria-live="polite">
      <template v-if="pasteRefused !== null">
        {{ t("app.rich_text.paste_refused", { count: pasteRefused, max: maxChars }) }}
      </template>
    </p>
    <p
      v-if="maxChars"
      class="rt-counter"
      :class="{ 'rt-counter--full': typed >= maxChars }"
      data-testid="rt-counter"
      aria-live="polite"
    >
      {{ t("app.rich_text.counter", { count: typed, max: maxChars }) }}
    </p>
    <Teleport to="body">
      <PdfImportDialog
        v-if="pdfImport"
        :pdf="pdfImport.pdf"
        :result="pdfImport.result"
        :doc="pdfImport.doc"
        :missing-images="pdfImport.missing"
        :file-name="pdfImport.name"
        :profile="profile"
        :context="context"
        :lang="lang"
        :label="label"
        :can-insert="true"
        :existing="modelValue"
        @apply="applyPdf"
        @cancel="cancelPdf"
      />
    </Teleport>
  </div>
</template>
