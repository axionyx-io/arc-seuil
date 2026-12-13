<script setup lang="ts">
// Onglet Apparence du Studio (V2-17 F) : gabarit de l'accueil par orientation. Chaque choix est montré aussitôt dans la
// tablette simulée (brouillon non enregistré, poussé au jumeau) ; « Enregistrer » écrit le brouillon (rien ne change sur
// les tablettes avant « Publier… »). La couleur de marque reste celle des réglages (une seule source, revue g-M1).
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError, errorMessage } from "@/lib/api";
import { TEMPLATES, type Template } from "@/app/studio/appearance/zones";
import { moveBlock, stepBlock, zoneOf, ZONE_ORDER, ZONE_MAX, type Zones } from "@/kiosk/layout/move";
import type { ZoneName } from "@/kiosk/layout/layout";
import { judge, problemKey, sameZones, type Problem } from "@/app/studio/appearance/guard_undo";
import TextBlockEditor from "@/app/studio/appearance/TextBlockEditor.vue";
import type { RichDoc } from "@/lib/rich_text/schema";
import { revealAboveBottom } from "@/lib/scroll_below_sticky";

interface Draft {
  document: {
    blocks: {
      id: string;
      kind: string;
      props?: Record<string, string>;
      text?: Record<string, string>;
      doc?: Record<string, RichDoc | null>;
    }[];
    orientations: Record<string, { template: Template; zones: Record<string, string[]> }>;
  } & Record<string, unknown>;
  lock_version: number | null;
  read_primary: string | null;
  problems: string[];
  variants: { primary_light: string | null; primary_dark: string | null };
  // Bloc « Texte » riche : documents par bloc et par langue (un bloc d'avant, converti à la lecture par le serveur).
  text_docs?: Record<string, Record<string, RichDoc | null>>;
}
const props = defineProps<{
  site: string;
  orientation?: "landscape" | "portrait";
  twin?: { push: (part: string, draft: unknown) => void };
  // Point 17 : évènements de la tablette simulée (dépôt d'un bloc, dépôt refusé, garde-fous mesurés), relayés par le Studio.
  twinEvent?: { seq: number; type: string; [key: string]: unknown } | null;
}>();
const emit = defineEmits<{ (e: "dirty", value: boolean): void; (e: "saved"): void }>();
const { t } = useI18n();
const draft = ref<Draft | null>(null);
const dirty = ref(false);
const busy = ref(false);
const message = ref<string | null>(null);
const failure = ref<string | null>(null);
const failureEl = ref<HTMLElement | null>(null);
const ORIENTATIONS = ["landscape", "portrait"] as const;

async function load() {
  draft.value = await api<Draft>(`/app/admin/kiosk_layout?site=${encodeURIComponent(props.site)}`);
  textHtml.value = {};
  readTextDocs();
  dirty.value = false;
  emit("dirty", false);
}
watch(
  () => props.site,
  () => void load(),
  { immediate: true },
);

// Numéro de rendu (revue ar-M1 bis, Axionyx 06h32) : chaque brouillon poussé porte un numéro croissant, que la
// tablette simulée renvoie avec sa mesure ; un déplacement n'est jugé que sur un rapport de SON rendu ou d'un rendu
// postérieur (la mesure dépend aussi de la densité, pas seulement de la disposition).
let renderSeq = 0;
function push(): number {
  if (!draft.value) return renderSeq;
  renderSeq += 1;
  // Poignée du jumeau (contrat §8 : twin.push) : un appel, pas une mutation de la prop.
  const handle = props.twin;
  handle?.push("appearance", {
    layout: draft.value.document,
    primary_light: draft.value.variants.primary_light,
    primary_dark: draft.value.variants.primary_dark,
    render: renderSeq,
    // HTML kiosk_html du bloc Texte (rendu serveur, aucun lien), comme la part publiée ; absent sans document.
    ...(Object.keys(textHtml.value).length ? { html: textHtml.value } : {}),
  });
  return renderSeq;
}

// ---- Bloc « Texte » riche (V2-17, point 15 « tous les textes ») ----------------------------------------------------
// Contraste du bloc mesuré par la tablette simulée (kiosk/design/text_contrast.ts, clé « block:<id> ») : fond réel de sa
// zone (couleurs illisibles désactivées dans le menu) et couleur la moins lisible du texte (avertissement sous 4,5:1).
interface TextLow {
  key: string;
  ratio: number;
  sample: string;
}
const textGround = ref<string | null>(null);
const textLow = ref<TextLow | null>(null);
function onTwinMessage(event: MessageEvent) {
  const data = event.data as { source?: string; v?: number; type?: string; code?: string; detail?: unknown };
  const frame = document.querySelector<HTMLIFrameElement>("iframe.tablet-twin__screen");
  if (event.origin !== window.location.origin || !frame || event.source !== frame.contentWindow) return;
  if (
    data?.source !== "seuil-twin" ||
    data.v !== 1 ||
    data.type !== "notice" ||
    data.code !== "text_contrast"
  )
    return;
  const detail = data.detail as
    { present?: string[]; low?: TextLow[]; grounds?: Record<string, string> } | undefined;
  const key = `block:${textBlock.value?.id ?? TEXT_ID}`;
  if (!detail?.present?.includes(key)) return; // bloc pas à l'écran : dernière mesure gardée
  textGround.value = detail.grounds?.[key] ?? null;
  textLow.value = detail.low?.find((item) => item.key === key) ?? null;
}
onMounted(() => window.addEventListener("message", onTwinMessage));
onBeforeUnmount(() => window.removeEventListener("message", onTwinMessage));
const TEXT_ID = "text";
const textBlock = computed(() => draft.value?.document.blocks.find((b) => b.kind === "text") ?? null);
const textDocs = ref<Record<string, RichDoc | null>>({});
const textHtml = ref<Record<string, Partial<Record<string, string>>>>({});
function readTextDocs() {
  const id = textBlock.value?.id;
  textDocs.value = (id && draft.value?.text_docs?.[id]) || {};
}
function changed() {
  dirty.value = true;
  message.value = null;
  emit("dirty", true);
  push();
}
function onTextDocs(value: Record<string, RichDoc | null>) {
  const block = textBlock.value;
  if (!block) return;
  textDocs.value = value;
  block.doc = value; // le serveur valide (profil layout) et réécrit le texte brut depuis le document
  changed();
}
function onTextHtml(html: Partial<Record<string, string>>) {
  const id = textBlock.value?.id;
  if (!id) return;
  textHtml.value = { ...textHtml.value, [id]: html };
  push();
}
// Ajouté en dernier dans la zone principale de chaque orientation (sinon la première zone qui a de la place).
function addText() {
  const doc = draft.value?.document;
  if (!doc || textBlock.value || judging.value) return;
  const places = Object.entries(doc.orientations).map(([orientation, layout]) => {
    const zone = (["main", "aside", "footer"] as ZoneName[]).find(
      (z) => (layout.zones[z] ?? []).length < ZONE_MAX[z],
    );
    return { orientation, layout, zone };
  });
  if (places.some((p) => !p.zone)) {
    announce.value = t("app.studio.appearance.text_block.no_room");
    return;
  }
  doc.blocks.push({ id: TEXT_ID, kind: "text", props: { align: "center", size: "m" }, text: {} });
  for (const { orientation, layout, zone } of places) {
    const zones = { ...layout.zones, [zone as string]: [...(layout.zones[zone as string] ?? []), TEXT_ID] };
    doc.orientations[orientation] = { ...layout, zones };
  }
  textDocs.value = {};
  announce.value = t("app.studio.appearance.text_block.added");
  changed();
}
function removeText() {
  const doc = draft.value?.document;
  const id = textBlock.value?.id;
  if (!doc || !id || judging.value) return;
  doc.blocks = doc.blocks.filter((b) => b.id !== id);
  for (const [orientation, layout] of Object.entries(doc.orientations)) {
    const zones = Object.fromEntries(
      Object.entries(layout.zones).map(([z, ids]) => [z, ids.filter((b) => b !== id)]),
    );
    doc.orientations[orientation] = { ...layout, zones };
  }
  textHtml.value = Object.fromEntries(Object.entries(textHtml.value).filter(([block]) => block !== id));
  announce.value = t("app.studio.appearance.text_block.removed");
  changed();
}
function choose(orientation: (typeof ORIENTATIONS)[number], template: Template) {
  const doc = draft.value?.document;
  const current = doc?.orientations[orientation];
  if (!doc || !current || current.template === template) return;
  doc.orientations[orientation] = { ...current, template }; // mêmes zones pour tous les gabarits : blocs inchangés
  dirty.value = true;
  message.value = null;
  emit("dirty", true);
  push();
}
const templateOf = computed(() => (o: string) => draft.value?.document.orientations[o]?.template);

// ---- Glisser-déposer et clavier (point 17, CDC E2) ----------------------------------------------------------------
// Les blocs se déplacent de place en place dans les zones du gabarit de l'orientation montrée par la tablette simulée.
// Garde-fous P5 impossibles à casser : aucun bloc n'est jamais retiré (move.ts), une zone pleine refuse le dépôt, et
// tout déplacement après lequel la tablette MESURE un bloc obligatoire hors de l'écran ou une cible < 44 px est annulé.
const shownOrientation = computed(() => props.orientation ?? "landscape");
const zones = computed<Zones>(() => draft.value?.document.orientations[shownOrientation.value]?.zones ?? {});
const blockKind = (id: string) => draft.value?.document.blocks.find((b) => b.id === id)?.kind ?? id;
const blockName = (id: string) => t(`app.studio.appearance.blocks.${blockKind(id)}`);
const zoneName = (zone: string) => t(`app.studio.appearance.zones.${zone}`);
const announce = ref("");
let baseline = new Set<string>();
let undo: {
  orientation: string;
  zones: Zones;
  next: Zones;
  render: number;
  block: string;
  dirty: boolean;
} | null = null;

// Revue ar-m4 (tranché par Axionyx 06h30) : tant qu'un déplacement attend son jugement, Enregistrer est inactif et
// aucun autre déplacement n'est pris ; sans rendu mesuré conforme sous 2 s, le déplacement est annulé (jamais une
// disposition non jugée gardée).
const JUDGE_TIMEOUT_MS = 2000;
const judging = ref(false);
let judgeTimer: number | undefined;
function settle() {
  undo = null;
  judging.value = false;
  window.clearTimeout(judgeTimer);
}
function revert(back: NonNullable<typeof undo>, reason: "move_undone" | "move_unmeasured" = "move_undone") {
  settle();
  const doc = draft.value?.document;
  const layout = doc?.orientations[back.orientation];
  if (doc && layout) {
    doc.orientations[back.orientation] = { ...layout, zones: back.zones as Record<string, string[]> };
    push();
  }
  // Brouillon rendu tel qu'avant le déplacement, état « modifié » compris (revue ar-M1).
  dirty.value = back.dirty;
  emit("dirty", back.dirty);
  announce.value = t(`app.studio.appearance.${reason}`, { block: blockName(back.block) });
  // r1 : la ligne revient dans sa zone d'origine ; le focus clavier la suit s'il était resté sur le bouton.
  void nextTick(() => {
    if (document.activeElement === document.body)
      document.querySelector<HTMLButtonElement>(`[data-block-row="${back.block}"] button`)?.focus();
  });
}
onBeforeUnmount(() => window.clearTimeout(judgeTimer));

function applyZones(next: Zones, block: string, text: string) {
  const doc = draft.value?.document;
  const layout = doc?.orientations[shownOrientation.value];
  if (!doc || !layout) return;
  if (judging.value) {
    // Revue kl-m1 : un déplacement refusé pendant l'attente du jugement est ANNONCÉ (jamais un geste sans effet muet).
    announce.value = t("app.studio.appearance.move_judging", { block: blockName(block) });
    return;
  }
  judging.value = true;
  window.clearTimeout(judgeTimer);
  judgeTimer = window.setTimeout(() => {
    if (undo) revert(undo, "move_unmeasured"); // aucun rapport : jamais « élément obligatoire » (écart démo e33b6b0e)
  }, JUDGE_TIMEOUT_MS);
  undo = {
    orientation: shownOrientation.value,
    zones: layout.zones as Zones,
    next,
    render: renderSeq + 1, // numéro du rendu poussé ci-dessous
    block,
    dirty: dirty.value,
  };
  doc.orientations[shownOrientation.value] = { ...layout, zones: next as Record<string, string[]> };
  dirty.value = true;
  message.value = null;
  emit("dirty", true);
  announce.value = text;
  push();
}
function moved(block: string, next: Zones) {
  const zone = zoneOf(next, block) as ZoneName;
  const place = (next[zone] ?? []).indexOf(block) + 1;
  return t("app.studio.appearance.moved", { block: blockName(block), zone: zoneName(zone), place });
}
function moveTo(block: string, zone: ZoneName, index: number) {
  const next = moveBlock(zones.value, block, zone, index);
  if (next) applyZones(next, block, moved(block, next));
  else if (zoneOf(zones.value, block) !== zone)
    announce.value = t("app.studio.appearance.zone_full", { zone: zoneName(zone), max: ZONE_MAX[zone] });
}
// r1 (geste du 08/12 06h41) : le focus clavier SUIT le bloc. Changer de zone recrée sa ligne dans la liste de l'autre
// zone ; le bouton pressé y reprend le focus (l'annonce dit déjà où le bloc est allé).
function step(block: string, direction: -1 | 1) {
  const next = stepBlock(zones.value, block, direction);
  if (!next) return;
  if (judging.value) return void applyZones(next, block, ""); // refusé et annoncé (kl-m1)
  applyZones(next, block, moved(block, next));
  void nextTick(() =>
    document
      .querySelector<HTMLButtonElement>(`[data-testid="block-${direction < 0 ? "up" : "down"}-${block}"]`)
      ?.focus(),
  );
}
// r2 : les boutons d'arrivée dans le pied n'en occupent que le tiers gauche (les deux tiers droits restent vides).
// Avertissement, jamais un refus (comme le contraste du logo).
const actionsInFooter = computed(() => (zones.value.footer ?? []).includes("actions"));
// La tablette simulée a rendu ET mesuré le brouillon de l'onglet (même disposition) : prête à disposer.
// Recalculée aussi quand le brouillon change : un rapport arrivé AVANT le brouillon de l'onglet (mesure de repli à
// 50 ms, bridge.ts) ne laisse plus « pas prête » une tablette qui montre déjà la même disposition.
const lastMeasured = ref<Zones | null>(null);
watch(shownOrientation, () => (lastMeasured.value = null)); // kd-m2 : jamais la mesure de l'autre orientation
const twinReady = computed(() => lastMeasured.value !== null && sameZones(lastMeasured.value, zones.value));
function onGuards(problems: Problem[], measured: Zones, render: number) {
  lastMeasured.value = measured;
  const pending = undo ? { zones: undo.next, render: undo.render } : null;
  const { verdict, breaking } = judge(problems, { zones: measured, render }, pending, baseline);
  if (verdict === "wait") return; // rapport d'un rendu antérieur au déplacement : ni jugé, ni pris pour base
  const back = undo;
  if (verdict === "undo" && back) return revert(back);
  settle();
  baseline = new Set(breaking.map(problemKey));
}
watch(
  () => props.twinEvent,
  (event) => {
    if (!event) return;
    if (event.type === "move") moveTo(String(event.block), event.zone as ZoneName, Number(event.index) || 0);
    else if (event.type === "move_refused")
      announce.value = t("app.studio.appearance.zone_full", {
        zone: zoneName(String(event.zone)),
        max: ZONE_MAX[event.zone as ZoneName],
      });
    else if (event.type === "guards")
      onGuards((event.problems as Problem[]) ?? [], (event.zones as Zones) ?? {}, Number(event.render) || 0);
  },
);

async function save() {
  if (!draft.value || judging.value) return; // disposition pas encore jugée : jamais enregistrée (ar-m4)
  busy.value = true;
  failure.value = null;
  try {
    draft.value = await api<Draft>("/app/admin/kiosk_layout", {
      method: "PATCH",
      body: JSON.stringify({
        site: props.site,
        document: draft.value.document,
        lock_version: draft.value.lock_version,
        read_primary: draft.value.read_primary,
      }),
    });
    readTextDocs();
    dirty.value = false;
    message.value = t("app.studio.appearance.saved");
    emit("dirty", false);
    emit("saved");
  } catch (error) {
    // 422 : les phrases du serveur (problèmes nommés) ; le message générique ne vaut que pour le réseau et les 500
    // (démo 272f0f55, relecture2 17h53).
    failure.value =
      error instanceof ApiError && error.status === 409
        ? t("app.studio.appearance.stale")
        : errorMessage(error, t("common.save_failed"), t("app.forbidden"), undefined, "");
    // À 390 px, le message naissait sous la barre d'onglets du bas (regeste ba07fed1 de relecture2) : amené à l'écran.
    await nextTick();
    if (failureEl.value) revealAboveBottom(failureEl.value);
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <div class="studio-appearance" data-testid="appearance-tab">
    <h2>{{ t("app.studio.appearance.title") }}</h2>
    <p class="studio-appearance__hint">{{ t("app.studio.appearance.hint") }}</p>
    <template v-if="draft">
      <fieldset v-for="orient in ORIENTATIONS" :key="orient" class="studio-appearance__templates">
        <legend>{{ t(`app.studio.appearance.orientation.${orient}`) }}</legend>
        <label v-for="template in TEMPLATES" :key="template" class="studio-appearance__option">
          <input
            type="radio"
            :name="`template-${orient}`"
            :value="template"
            :checked="templateOf(orient) === template"
            :data-testid="`template-${orient}-${template}`"
            @change="choose(orient, template)"
          />
          {{ t(`app.studio.appearance.templates.${template}`) }}
        </label>
      </fieldset>
      <section class="studio-appearance__texts" data-testid="appearance-texts">
        <TextBlockEditor
          v-if="textBlock"
          :block="textBlock.id"
          :ground="textGround"
          :low="textLow"
          :model-value="textDocs"
          @update:model-value="onTextDocs"
          @html="onTextHtml"
        />
        <div class="studio-appearance__actions">
          <button
            v-if="!textBlock"
            type="button"
            class="button"
            data-testid="text-block-add"
            @click="addText"
          >
            {{ t("app.studio.appearance.text_block.add") }}
          </button>
          <button v-else type="button" class="button" data-testid="text-block-remove" @click="removeText">
            {{ t("app.studio.appearance.text_block.remove") }}
          </button>
        </div>
      </section>
      <section
        class="studio-appearance__blocks"
        data-testid="appearance-blocks"
        :data-twin-ready="twinReady ? 'true' : 'false'"
      >
        <h3>{{ t("app.studio.appearance.blocks_title") }}</h3>
        <p class="studio-appearance__hint">{{ t("app.studio.appearance.blocks_hint") }}</p>
        <div v-for="zone in ZONE_ORDER" :key="zone" class="studio-appearance__zone" :data-zone-list="zone">
          <h4>{{ zoneName(zone) }}</h4>
          <ul>
            <li
              v-for="id in zones[zone] ?? []"
              :key="id"
              class="studio-appearance__block"
              :data-block-row="id"
            >
              <span>{{ blockName(id) }}</span>
              <button
                type="button"
                class="button button--small"
                :aria-label="t('app.studio.appearance.move_up', { block: blockName(id) })"
                :data-testid="`block-up-${id}`"
                @click="step(id, -1)"
              >
                ↑
              </button>
              <button
                type="button"
                class="button button--small"
                :aria-label="t('app.studio.appearance.move_down', { block: blockName(id) })"
                :data-testid="`block-down-${id}`"
                @click="step(id, 1)"
              >
                ↓
              </button>
            </li>
          </ul>
        </div>
        <p
          v-if="actionsInFooter"
          class="notice-info studio-notice--warn"
          data-testid="footer-actions-warning"
        >
          {{ t("app.studio.appearance.footer_actions_warning") }}
        </p>
        <p class="visually-hidden" role="status" aria-live="polite" data-testid="arrange-status">
          {{ announce }}
        </p>
        <p v-if="announce" class="notice-info" aria-hidden="true">{{ announce }}</p>
      </section>
      <div class="studio-appearance__actions">
        <button
          type="button"
          class="button"
          :disabled="!dirty || busy || judging"
          data-testid="appearance-save"
          @click="save"
        >
          {{ t("app.studio.appearance.save") }}
        </button>
        <p v-if="message" class="notice-info" role="status">{{ message }}</p>
        <p
          v-if="failure"
          ref="failureEl"
          class="notice-info studio-notice--alert"
          role="alert"
          data-testid="appearance-failure"
        >
          {{ failure }}
        </p>
      </div>
    </template>
  </div>
</template>
