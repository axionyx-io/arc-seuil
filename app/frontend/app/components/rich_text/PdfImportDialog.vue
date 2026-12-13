<script setup lang="ts">
// Écran de RÉCONCILIATION de l'import PDF (V2 point 16, plan §3.6, innovation 3) : le PDF d'origine à gauche (pages
// dessinées par pdf.js), le contenu reconstruit à droite, déjà MODIFIABLE (même éditeur que le champ), et le rapport de
// fidélité : part du texte reprise, titres, listes, tableaux, images, en-têtes et pieds retirés, mots recollés, et les
// zones « à vérifier » liées des deux côtés (« Voir » encadre la zone dans le PDF et sélectionne son texte à droite).
// Rien n'est remplacé sans choisir « Remplacer », « Insérer ici » ou « Annuler » (P5). Dialogue MODAL plein écran par
// FocusPanel (pi-M5) : focus à l'ouverture, reste de la page inert, Échap = Annuler, focus rendu au bouton « Importer un
// PDF ». Aucun style écrit par le script (pi-m1) : pages mises à l'échelle par la feuille, zone encadrée en SVG.
import { computed, nextTick, onMounted, ref, useId } from "vue";
import FocusPanel from "@/app/components/FocusPanel.vue";
import { useI18n } from "vue-i18n";
import type { PDFDocumentProxy } from "pdfjs-dist";
import RichTextEditor from "./RichTextEditor.vue";
import { allows, richTextSchema, type Profile, type RichDoc } from "@/lib/rich_text/schema";
import type { Reconstruction, Zone } from "@/lib/pdf_import/model";
import { flattened, textShare, visibleChars } from "@/lib/pdf_import/document";

const props = defineProps<{
  pdf: PDFDocumentProxy;
  result: Reconstruction;
  doc: RichDoc;
  missingImages: number;
  fileName: string;
  profile: Profile;
  context: string;
  lang: string;
  label: string;
  canInsert: boolean;
  existing?: RichDoc | null; // contenu actuel du champ : « Insérer ici » l'ajoute au texte importé
}>();
const emit = defineEmits<{
  (e: "apply", value: { doc: RichDoc; mode: "replace" | "insert" }): void;
  (e: "cancel"): void;
}>();
const { t, locale } = useI18n();
const editorId = useId();
const root = ref<HTMLElement | null>(null);
const draft = ref<RichDoc>(props.doc);
const pagesHost = ref<HTMLElement | null>(null);
const sizes = ref<{ width: number; height: number }[]>([]);
const zone = ref<{ page: number; box: Zone["box"] } | null>(null);

const report = computed(() => props.result.report);
// Part du texte reprise : les caractères illisibles restent au dénominateur (geste 08/12 : jamais « 100 % » à côté de
// zones « texte illisible ») ; seuls les signes de mise en page retirés à dessein en sont ôtés (marks).
// Jamais « 100 % » tant qu'une correction ou un doute reste (zones à vérifier : texte invisible écarté, blancs
// déduits de la position, tableau sans traits…) : le taux et les zones disent la même chose (geste 08/12).
const share = computed(() => {
  const raw = Math.floor(textShare(draft.value, report.value.sourceChars - report.value.marks) * 100);
  return report.value.zones.length ? Math.min(raw, 99) : raw;
});
// Ramené au texte : seulement ce que CE PDF contient (geste du parcours 08/12, b) ; les images ont leur propre ligne.
const lost = computed(() => {
  const present: Record<string, number> = {
    heading: report.value.headings,
    bulletList: report.value.lists,
    table: report.value.tables,
  };
  const kinds = flattened(props.profile).filter((k) => (present[k] ?? 0) > 0);
  const names = kinds.map((k) => t(`app.rich_text.pdf.flattened_kinds.${k}`));
  if (!names.length) return "";
  // Repli (pc-m1) : navigateur sans Intl.ListFormat (WebKit ancien) → simple énumération, rien ne casse.
  return typeof Intl.ListFormat === "function"
    ? new Intl.ListFormat(locale.value, { type: "conjunction" }).format(names)
    : names.join(", ");
});
// Limite du champ dite AVANT d'insérer (a) : « Remplacer » = le texte importé ; « Insérer ici » = importé + existant.
// L'insertion reste possible ; l'enregistrement la refusera tant que le texte dépasse (serveur, rich_text.too_long).
const tooLong = computed(() => {
  const max = richTextSchema.profiles[props.profile].text_chars;
  const imported = visibleChars(draft.value);
  if (imported > max) return t("app.rich_text.pdf.too_long_replace", { max, count: imported });
  const inserted = imported + visibleChars(props.existing);
  if (props.canInsert && inserted > max)
    return t("app.rich_text.pdf.too_long_insert", { max, count: inserted });
  return "";
});
const imagesAllowed = computed(() => allows(props.profile, "image"));

onMounted(async () => {
  const { renderPage } = await import("@/lib/pdf_import/index");
  await nextTick();
  const canvases = Array.from(pagesHost.value?.querySelectorAll("canvas") ?? []);
  for (const [i, canvas] of canvases.entries())
    sizes.value[i] = await renderPage(props.pdf, i + 1, canvas, 560);
});

// « Voir » : la zone encadrée sur sa page (défilement jusqu'à elle), et son texte cherché dans l'éditeur de droite.
async function show(z: Zone) {
  zone.value = { page: z.page, box: z.box };
  await nextTick();
  pagesHost.value?.querySelector(".pdf-import__zone rect")?.scrollIntoView({ block: "center" });
  const words = z.excerpt.split(/[\s|]+/).filter((w) => w.length > 2)[0];
  // Par attribut, sans CSS.escape (absent de jsdom : rejet non géré relevé par la revue pi2-M3).
  const surface = Array.from(root.value?.querySelectorAll<HTMLElement>("[id]") ?? []).find(
    (el) => el.id === editorId,
  );
  if (words && surface) {
    const walker = document.createTreeWalker(surface, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const i = (n.nodeValue ?? "").indexOf(words);
      if (i < 0) continue;
      const range = document.createRange();
      range.setStart(n, i);
      range.setEnd(n, i + words.length);
      const sel = window.getSelection();
      sel?.removeAllRanges();
      sel?.addRange(range);
      (n.parentElement as HTMLElement | null)?.scrollIntoView({ block: "center" });
      break;
    }
  }
}
</script>

<template>
  <div class="pdf-import" data-testid="pdf-import">
    <FocusPanel
      class="pdf-import__dialog"
      :title="t('app.rich_text.pdf.title', { name: fileName })"
      :heading="2"
      modal
      @cancel="emit('cancel')"
    >
      <div ref="root" class="pdf-import__body">
        <div class="pdf-import__actions">
          <button
            type="button"
            class="button"
            data-testid="pdf-replace"
            @click="emit('apply', { doc: draft, mode: 'replace' })"
          >
            {{ t("app.rich_text.pdf.replace") }}
          </button>
          <button
            v-if="canInsert"
            type="button"
            class="button button--ghost"
            data-testid="pdf-insert"
            @click="emit('apply', { doc: draft, mode: 'insert' })"
          >
            {{ t("app.rich_text.pdf.insert") }}
          </button>
          <button type="button" class="button button--ghost" data-testid="pdf-cancel" @click="emit('cancel')">
            {{ t("app.rich_text.pdf.cancel") }}
          </button>
        </div>
        <section
          class="pdf-import__report"
          data-testid="pdf-report"
          :aria-label="t('app.rich_text.pdf.report')"
        >
          <p class="pdf-import__share">
            <!-- Sans texte (image seule, bombe retirée) : jamais « 100 % repris » (geste 08/12, 93_bombe_image). -->
            <strong v-if="report.sourceChars - report.marks > 0">{{
              t("app.rich_text.pdf.share", { share })
            }}</strong>
            <strong v-else data-testid="pdf-no-text">{{ t("app.rich_text.pdf.no_text") }}</strong>
            <span v-if="report.zones.length" data-testid="pdf-doubt">{{
              ` ${t("app.rich_text.pdf.doubt")}`
            }}</span>
            {{
              t("app.rich_text.pdf.counts", {
                pages: report.pages,
                headings: report.headings,
                lists: report.lists,
                tables: report.tables,
                images: report.images - missingImages,
              })
            }}
          </p>
          <ul class="pdf-import__notes">
            <li v-if="report.repeated">
              {{ t("app.rich_text.pdf.repeated", { count: report.repeated }, report.repeated) }}
            </li>
            <li v-if="report.joined">
              {{ t("app.rich_text.pdf.joined", { count: report.joined }, report.joined) }}
            </li>
            <li v-if="tooLong" class="pdf-import__warning" data-testid="pdf-too-long">{{ tooLong }}</li>
            <li v-if="missingImages">
              {{
                t(
                  imagesAllowed ? "app.rich_text.pdf.missing_images" : "app.rich_text.pdf.images_not_allowed",
                  { count: missingImages },
                  missingImages,
                )
              }}
            </li>
            <li v-if="report.oversizedImages" data-testid="pdf-oversized">
              {{
                t("app.rich_text.pdf.oversized", { count: report.oversizedImages }, report.oversizedImages)
              }}
            </li>
            <li v-if="lost" data-testid="pdf-flattened">
              {{ t("app.rich_text.pdf.flattened", { what: lost }) }}
            </li>
          </ul>
          <div v-if="report.zones.length" class="pdf-import__zones" data-testid="pdf-zones">
            <h3>
              {{ t("app.rich_text.pdf.to_check", { count: report.zones.length }, report.zones.length) }}
            </h3>
            <ul>
              <li v-for="(z, i) in report.zones" :key="i">
                <!-- zw-m2 : un groupe de lignes devinées = UNE ligne dépliable (details/summary : clavier et lecteur
                     d'écran natifs), qui liste les lignes au dépliage. -->
                <details v-if="z.kind === 'layout_guess_group'" data-testid="pdf-zone-group">
                  <summary>
                    {{
                      t("app.rich_text.pdf.zones.layout_guess_group", { page: z.page, count: z.count ?? 1 })
                    }}
                  </summary>
                  <ul>
                    <li v-for="(line, j) in z.lines ?? []" :key="j">« {{ line }} »</li>
                  </ul>
                  <button type="button" class="link" @click="show(z)">
                    {{ t("app.rich_text.pdf.show") }}
                  </button>
                </details>
                <template v-else>
                  {{ t(`app.rich_text.pdf.zones.${z.kind}`, { page: z.page }) }}
                  <template v-if="z.excerpt"> — « {{ z.excerpt }} »</template>
                  <button type="button" class="link" @click="show(z)">
                    {{ t("app.rich_text.pdf.show") }}
                  </button>
                </template>
              </li>
            </ul>
          </div>
        </section>
        <div class="pdf-import__panes">
          <div
            ref="pagesHost"
            class="pdf-import__source"
            :aria-label="t('app.rich_text.pdf.source')"
            role="region"
            tabindex="0"
          >
            <div v-for="n in report.pages" :key="n" class="pdf-import__page" :data-page="n">
              <canvas :aria-label="t('app.rich_text.pdf.page', { n })" role="img"></canvas>
              <svg
                v-if="zone && zone.page === n && sizes[n - 1]"
                class="pdf-import__zone"
                aria-hidden="true"
                :viewBox="`0 0 ${sizes[n - 1]!.width} ${sizes[n - 1]!.height}`"
                preserveAspectRatio="none"
              >
                <rect
                  :x="zone.box.x"
                  :y="zone.box.y"
                  :width="Math.max(4, zone.box.w)"
                  :height="Math.max(4, zone.box.h)"
                  rx="2"
                />
              </svg>
            </div>
          </div>
          <div class="pdf-import__result" role="region" :aria-label="t('app.rich_text.pdf.result')">
            <RichTextEditor
              :id="editorId"
              v-model="draft"
              :profile="profile"
              :context="context"
              :lang="lang"
              :label="t('app.rich_text.pdf.result_label', { label })"
              :importable="false"
            />
          </div>
        </div>
      </div>
    </FocusPanel>
  </div>
</template>
