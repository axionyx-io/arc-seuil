<script setup lang="ts">
// Ligne du parcours (V2-14) : SVG maison, sans bibliothèque. Positions en attributs SVG seulement (CSP sans style en
// ligne, ADR-0009) ; apparence par les classes de backoffice.css. Arbre ARIA : chaque station et chaque aiguillage est
// un treeitem focusable ; le clavier est traité par l'onglet (flèches, Entrée, Suppr, Alt+↑/↓).
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import type { Line, LineItem, TypeField } from "./model";
import { STEP_SECONDS } from "./model";
import { itemLabel, itemSummary, laneSentence } from "./labels";
import { wrapText } from "./wrap";

const props = defineProps<{
  line: Line;
  fields: TypeField[];
  selected: string | null;
  lit: Set<string>;
  dragging: boolean;
  hot: string | null;
  readonly?: boolean;
  formSkipped?: boolean;
}>();
const emit = defineEmits<{ select: [id: string] }>();
const { t } = useI18n();

const ROW = 56;
const INDENT = 32;
const X0 = 24;
// Ligne supplémentaire d'un nom (15 px, gras), d'un détail (13 px) ou d'un libellé d'aiguillage (14 px) passé à la ligne.
const LABEL_LINE = 19;
const SUB_LINE = 16;
const LANE_LINE = 17;
interface Row {
  key: string;
  kind: "item" | "lane";
  depth: number;
  y: number;
  h: number; // hauteur de la rangée : ROW, plus une ligne par passage à la ligne du nom, du détail ou de l'aiguillage
  names: string[]; // nom de la station, coupé aux espaces pour tenir dans la largeur (un nom de champ peut être long)
  lines: string[]; // détail (station) ou libellé (aiguillage), coupé de même
  item?: LineItem;
  label: string;
  sub: string;
  skipped?: boolean;
  drop: string; // cible de dépôt : « after:<id> » ou « into:<id>:<voie> »
}

const rows = computed<Row[]>(() => {
  const out: Row[] = [];
  const walk = (list: Line, depth: number) => {
    for (const item of list) {
      // « Formulaire » d'un type sans champ personnalisé : sautée par la tablette, montrée comme telle (0 s).
      const skipped = item.kind === "step" && item.step === "form" && props.formSkipped === true;
      const seconds = item.kind === "step" && !skipped ? (STEP_SECONDS[item.step] ?? 30) : 0;
      out.push({
        key: item.id,
        kind: "item",
        depth,
        y: 0,
        h: ROW,
        names: [],
        lines: [],
        item,
        label: itemLabel(t, item, props.fields),
        skipped,
        sub: [
          itemSummary(t, item),
          skipped ? t("app.journeys.form_skipped") : "",
          seconds ? t("app.journeys.seconds", { n: seconds }) : "",
        ]
          .filter(Boolean)
          .join(" · "),
        drop: `after:${item.id}`,
      });
      if (item.kind !== "branch") continue;
      item.lanes.forEach((lane, index) => {
        out.push({
          key: `${item.id}/${index}`,
          kind: "lane",
          depth: depth + 1,
          y: 0,
          h: ROW,
          names: [],
          lines: [],
          label: laneSentence(t, item.condition, lane.equals, props.fields),
          sub: "",
          drop: `into:${item.id}:${index}`,
        });
        walk(lane.items, depth + 1);
      });
      out.push({
        key: `${item.id}/otherwise`,
        kind: "lane",
        depth: depth + 1,
        y: 0,
        h: ROW,
        names: [],
        lines: [],
        label: t("app.journeys.lane_otherwise"),
        sub: "",
        drop: `into:${item.id}:otherwise`,
      });
      walk(item.otherwise, depth + 1);
    }
  };
  walk(props.line, 0);
  // Passage à la ligne (jamais coupé au bord du repère, verdict de la remise v4 du guide, 12/12 : à 320-392 px de
  // colonne, « aucun champ personnalisé : la tablette saute cette étape » sortait du dessin). Hauteurs cumulées.
  let y = 0;
  for (const row of out) {
    const room = width.value - (x(row.depth) + 22) - 8;
    row.names = row.kind === "lane" ? [] : wrap(row.label, room, "label");
    row.lines =
      row.kind === "lane" ? wrap(row.label, room, "lane") : row.sub ? wrap(row.sub, room, "sub") : [];
    const extra =
      Math.max(0, row.names.length - 1) * LABEL_LINE +
      Math.max(0, row.lines.length - 1) * (row.kind === "lane" ? LANE_LINE : SUB_LINE);
    row.y = y;
    row.h = ROW + extra;
    y += row.h;
  }
  return out;
});
// Un seul arrêt de tabulation : la ligne choisie, sinon la première (Tab entre toujours dans l'arbre).
const tabStop = computed(
  () => rows.value.find((row) => row.key === props.selected)?.key ?? rows.value[0]?.key,
);
const height = computed(() => {
  const last = rows.value[rows.value.length - 1];
  return (last ? last.y + last.h : 0) + 8;
});
const x = (depth: number) => X0 + depth * INDENT;
// Dessin à l'échelle 1 : la largeur du repère suit celle de la boîte (sinon, dans la colonne étroite du Studio, le
// repère de 640 était réduit et le texte des stations tombait à ≈ 8 px, vu le 07/12 à 1440 px).
const svg = ref<SVGSVGElement | null>(null);
const width = ref(640);
// Largeur d'un texte mesurée par le navigateur, dans la police de la station (trois <text> cachés, mêmes classes),
// une fois les polices chargées (document.fonts.ready) ; avant (premier rendu, jsdom), estimation large (0,62 em par
// caractère), qui coupe plutôt trop tôt.
type TextKind = "label" | "sub" | "lane";
const SIZES: Record<TextKind, number> = { label: 15, sub: 13, lane: 14 };
const measureLabel = ref<SVGTextElement | null>(null);
const measureSub = ref<SVGTextElement | null>(null);
const measureLane = ref<SVGTextElement | null>(null);
const measured = ref(false);
function textWidth(text: string, kind: TextKind): number {
  const el = measured.value ? { label: measureLabel, sub: measureSub, lane: measureLane }[kind].value : null;
  if (!el || typeof el.getComputedTextLength !== "function") return text.length * SIZES[kind] * 0.62;
  el.textContent = text;
  return el.getComputedTextLength();
}
function wrap(text: string, room: number, kind: TextKind): string[] {
  return wrapText(text, room, (part) => textWidth(part, kind));
}
let observer: ResizeObserver | undefined;
onMounted(() => {
  if (!svg.value || typeof ResizeObserver === "undefined") return;
  observer = new ResizeObserver(([entry]) => {
    if (entry && entry.contentRect.width > 0)
      width.value = Math.max(280, Math.round(entry.contentRect.width));
  });
  observer.observe(svg.value);
  // Mesure dans la police réelle : après son chargement, jamais avec la police de repli (largeurs fausses).
  const fonts = document.fonts as FontFaceSet | undefined;
  if (fonts?.ready) void fonts.ready.then(() => (measured.value = true));
  else measured.value = true;
});
onBeforeUnmount(() => observer?.disconnect());
</script>

<template>
  <svg
    ref="svg"
    class="journeys-line"
    role="tree"
    :aria-label="t('app.journeys.line_label')"
    :viewBox="`0 0 ${width} ${height}`"
    :height="height"
    width="100%"
    preserveAspectRatio="xMinYMin meet"
    data-testid="journey-line"
  >
    <g v-for="row in rows" :key="row.key" :transform="`translate(0 ${row.y})`">
      <line class="journeys-line__rail" :x1="x(row.depth)" :y1="0" :x2="x(row.depth)" :y2="row.h" />
      <g
        v-if="row.kind === 'item'"
        role="treeitem"
        :tabindex="row.key === tabStop ? 0 : -1"
        class="journeys-station"
        :class="{
          'journeys-station--selected': row.key === selected,
          'journeys-station--dim': lit.size > 0 && row.item!.kind === 'step' && !lit.has(row.key),
          'journeys-station--skipped': row.skipped,
          'journeys-station--branch': row.item!.kind === 'branch',
        }"
        :aria-level="row.depth + 1"
        :aria-selected="row.key === selected"
        :aria-label="row.sub ? `${row.label}, ${row.sub}` : row.label"
        :data-id="row.key"
        @click="emit('select', row.key)"
      >
        <rect class="journeys-station__hit" x="1" y="2" :width="width - 2" :height="row.h - 4" rx="10" />
        <circle
          v-if="row.item!.kind === 'step'"
          class="journeys-station__dot"
          :cx="x(row.depth)"
          cy="28"
          r="9"
        />
        <path
          v-else
          class="journeys-station__diamond"
          :d="`M ${x(row.depth)} 17 l 11 11 l -11 11 l -11 -11 z`"
        />
        <!-- Un seul <text>, deux lignes : le texte visible lu par les aides techniques garde l'espace entre le nom et le
             détail (WCAG 2.5.3, nom accessible qui contient le texte visible). L'espace est DANS le libellé : le
             compilateur de gabarits retire celui qui sépare deux balises. -->
        <!-- Texte des tspan par v-text : aucune espace de tête ou de fin ajoutée par la mise en forme du gabarit. -->
        <text>
          <tspan
            v-for="(part, i) in row.names"
            :key="`n${i}`"
            class="journeys-station__label"
            :x="x(row.depth) + 22"
            :y="26 + i * LABEL_LINE"
            v-text="`${part} `"
          />
          <tspan
            v-for="(part, i) in row.lines"
            :key="`s${i}`"
            class="journeys-station__sub"
            :x="x(row.depth) + 22"
            :y="45 + (row.names.length - 1) * LABEL_LINE + i * SUB_LINE"
            v-text="i < row.lines.length - 1 ? `${part} ` : part"
          />
        </text>
      </g>
      <g
        v-else
        role="treeitem"
        :tabindex="row.key === tabStop ? 0 : -1"
        class="journeys-station journeys-lane"
        :class="{ 'journeys-station--selected': row.key === selected }"
        :aria-level="row.depth + 1"
        :aria-selected="row.key === selected"
        :aria-label="row.label"
        :data-id="row.key"
        :data-lane="row.key"
        @click="emit('select', row.key)"
      >
        <rect class="journeys-station__hit" x="1" y="2" :width="width - 2" :height="row.h - 4" rx="10" />
        <text class="journeys-lane__label">
          <tspan
            v-for="(part, i) in row.lines"
            :key="i"
            :x="x(row.depth) + 22"
            :y="33 + i * LANE_LINE"
            v-text="i < row.lines.length - 1 ? `${part} ` : part"
          />
        </text>
      </g>
      <circle
        v-if="!readonly"
        class="journeys-drop"
        :class="{ 'journeys-drop--on': dragging, 'journeys-drop--hot': hot === row.drop }"
        :cx="x(row.kind === 'lane' ? row.depth : row.depth)"
        :cy="row.h - 2"
        r="7"
        :data-drop="row.drop"
      />
    </g>
    <!-- Mesure des textes (cachée, hors arbre ARIA) : mêmes classes, donc même police que les stations. -->
    <text
      ref="measureLabel"
      class="journeys-station__label"
      visibility="hidden"
      aria-hidden="true"
      x="0"
      y="0"
    />
    <text ref="measureSub" class="journeys-station__sub" visibility="hidden" aria-hidden="true" x="0" y="0" />
    <text ref="measureLane" class="journeys-lane__label" visibility="hidden" aria-hidden="true" x="0" y="0" />
  </svg>
</template>
