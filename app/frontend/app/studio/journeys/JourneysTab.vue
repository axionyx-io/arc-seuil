<script setup lang="ts">
// Onglet « Parcours » du Studio de la tablette (V2-14, ADR-0032 ; contrat du jumeau et de la publication §8) : la ligne du
// parcours d'un type de visiteur, sa palette d'étapes, ses garde-fous et ses chemins. L'onglet enregistre SON brouillon
// (journey_versions) ; il ne publie jamais (un seul « Publier… », celui de la coquille). Chaque changement est poussé au
// jumeau (twin.push) : la tablette simulée joue le brouillon sans aller-retour serveur. Le chemin d'un visiteur se calcule
// avec pathFor, la même fonction que la tablette et le serveur.
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { pathFor, stepsFor, type JourneyDocument, type JourneyValue } from "@/lib/journey";
import LoadFailed from "@/components/LoadFailed.vue";
import { appTimeZone, formatInZone, formatTimeInZone } from "@/lib/datetime";
import JourneyLine from "./JourneyLine.vue";
import StepPalette from "./StepPalette.vue";
import StationInspector from "./StationInspector.vue";
import JourneysCompareStrip from "./JourneysCompareStrip.vue";
import FocusPanel from "@/app/components/FocusPanel.vue";
import {
  draftToken,
  getVersion,
  listJourneys,
  listVersions,
  restoreVersion,
  saveDraft,
  typeView,
  validateJourney,
  type DraftToken,
  type DraftWrite,
  type JourneyError,
  type JourneyVersionSummary,
  type StaleDraft,
  type JourneyTypeRow,
  type JourneyTypeView,
} from "./api";
import {
  REQUIRED_STEPS,
  BRANCH_FACTS,
  allPaths,
  branchableFields,
  canMove,
  find,
  firstValue,
  flatten,
  insert,
  move,
  newId,
  paletteSteps,
  remove,
  seconds,
  toDocument,
  toLine,
  update,
  UneditableJourney,
  type Line,
  type LineItem,
  type Persona,
  type Place,
} from "./model";
import { conditionLabel, errorSentence, itemLabel, stepLabel, valueLabel, type TwinHandle } from "./labels";

const props = withDefaults(
  defineProps<{
    site: string;
    locale?: string;
    orientation?: "landscape" | "portrait";
    twin?: TwinHandle | null;
    // Part « journeys » de la version effective, fournie par la coquille (lecture seule) : { version, sha256 } par
    // type, et `document` si la coquille le joint. Sans document, « Comparer » le cherche (getVersion).
    published?: {
      types?: Record<string, { version?: string; sha256?: string; document?: JourneyDocument }>;
    } | null;
    // État « Comparer » de la coquille (setCompare) et plein écran de la tablette (prop `full`, contrat §8.1).
    comparing?: boolean;
    full?: boolean;
    // Fuseau du site (heures dites à l'écran : « modifié à HH:MM ») ; à défaut, celui de l'entité.
    siteTimeZone?: string;
    // Type à ouvrir (lien « Modifier le parcours dans le Studio » de la fiche du type).
    initialType?: string;
  }>(),
  {
    locale: "fr",
    orientation: "landscape",
    twin: null,
    published: null,
    comparing: false,
    full: false,
    initialType: "",
    siteTimeZone: "",
  },
);
const emit = defineEmits<{ dirty: [dirty: boolean]; saved: [] }>();
const { t, te, locale: uiLocale } = useI18n();

const rawRows = ref<JourneyTypeRow[]>([]);
// Libellés (types, questions, options) dans la langue de l'interface du back-office.
const rows = computed<JourneyTypeView[]>(() => rawRows.value.map((r) => typeView(r, String(uiLocale.value))));
const uneditableTypes = ref(new Set<string>());
// Jeton du brouillon LU par type (contrôle de concurrence, revue E6-M2) et brouillon changé ailleurs (409 « stale ») :
// le brouillon local est gardé tel quel tant que l'utilisateur n'a pas rechargé.
const tokens = ref<Record<string, DraftToken>>({});
const stale = ref<Record<string, StaleDraft>>({});
const loadError = ref<unknown>(null);
const current = ref("");
const lines = ref<Record<string, Line>>({});
const savedJson = ref<Record<string, string>>({});
const history = new Map<string, { undo: Line[]; redo: Line[] }>();
const selected = ref<string | null>(null);
const inspecting = ref(false);
const live = ref("");
const liveBad = ref(false);
// Identifiant demandé par l'adresse et inconnu (revue de code tx-m4) : son message s'efface au premier choix d'un type.
const unknownType = ref("");
const serverErrors = ref<JourneyError[]>([]);
const saving = ref(false);
const persona = ref<Persona>({ answers: {}, facts: {} });

const uneditable = computed(() => uneditableTypes.value.has(current.value));
const row = computed(() => rows.value.find((r) => r.public_id === current.value) ?? null);
const fields = computed(() => row.value?.fields ?? []);
// Type sans champ personnalisé : la tablette saute « Formulaire » (store.flow) ; la ligne et les chemins le montrent.
const formSkipped = computed(() => row.value?.formSkipped === true);
const line = computed<Line>(() => lines.value[current.value] ?? []);
const document = computed<JourneyDocument>(() => toDocument(line.value));
const isDirty = computed(() =>
  Object.keys(lines.value).some((id) => JSON.stringify(toDocument(lines.value[id])) !== savedJson.value[id]),
);
// Document publié pour « Comparer » : celui que la coquille joint, sinon la version publiée cherchée par l'API
// (published_version.id du site, à défaut la version de la part publiée), en cache par id de version. Le bandeau ne
// dit « non disponible » que s'il n'y a aucune version publiée ou si l'appel échoue (404 compris).
const versionCache = ref<Record<string, JourneyDocument | "failed">>({});
const publishedVersionId = computed(
  () => row.value?.published_version?.id ?? props.published?.types?.[current.value]?.version ?? null,
);
const publishedDocument = computed<JourneyDocument | null>(() => {
  const given = props.published?.types?.[current.value]?.document;
  if (given) return given;
  const cached = publishedVersionId.value ? versionCache.value[publishedVersionId.value] : undefined;
  return cached && cached !== "failed" ? cached : null;
});
const publishedPending = computed(
  () =>
    !publishedDocument.value &&
    !!publishedVersionId.value &&
    versionCache.value[publishedVersionId.value] !== "failed",
);
const fetching = new Set<string>();
watch(
  [() => props.comparing, current, publishedVersionId],
  () => {
    const id = publishedVersionId.value;
    const type = current.value;
    if (!props.comparing || !type || !id) return;
    if (props.published?.types?.[type]?.document || id in versionCache.value || fetching.has(id)) return;
    fetching.add(id);
    getVersion(type, id)
      .then((version) => (versionCache.value = { ...versionCache.value, [id]: version.document }))
      .catch(() => (versionCache.value = { ...versionCache.value, [id]: "failed" }))
      .finally(() => fetching.delete(id));
  },
  { immediate: true },
);

// ---------- Chargement ----------
async function load() {
  loadError.value = null;
  try {
    rawRows.value = (await listJourneys(props.site)).visitor_types;
    const next: Record<string, Line> = {};
    const saved: Record<string, string> = {};
    const refused = new Set<string>();
    for (const r of rawRows.value) {
      try {
        next[r.public_id] = toLine(r.draft.document);
      } catch (e) {
        if (!(e instanceof UneditableJourney)) throw e;
        next[r.public_id] = [];
        refused.add(r.public_id);
      }
      saved[r.public_id] = JSON.stringify(toDocument(next[r.public_id]));
    }
    lines.value = next;
    savedJson.value = saved;
    uneditableTypes.value = refused;
    tokens.value = Object.fromEntries(rawRows.value.map((r) => [r.public_id, draftToken(r.draft)]));
    stale.value = {};
    // Type demandé par l'adresse (?type=, lien de la fiche du type) : choisi ; inconnu ou d'une autre entité : le premier
    // type, et on le dit (geste du 08/12 06h42 : le lien ouvrait « Visiteur » au lieu d'« Intervenant »).
    const wanted = rows.value.find((r) => r.public_id === props.initialType)?.public_id;
    current.value = wanted ?? rows.value[0]?.public_id ?? "";
    if (props.initialType && !wanted) {
      say(t("app.journeys.type_unknown"), true);
      unknownType.value = props.initialType;
    }
  } catch (e) {
    loadError.value = e;
  }
}
onMounted(load);
// Retour arrière ou nouveau lien vers un autre type, onglet déjà ouvert : même règle qu'au chargement.
watch(
  () => props.initialType,
  (id) => {
    if (!id || rawRows.value.length === 0 || id === current.value) return;
    if (rows.value.some((r) => r.public_id === id)) chooseType(id);
    else {
      if (rows.value[0]) chooseType(rows.value[0].public_id); // le défaut, comme au chargement
      say(t("app.journeys.type_unknown"), true);
      unknownType.value = id;
    }
  },
);

// ---------- Changements (avec annuler / rétablir) ----------
function stack() {
  const key = current.value;
  if (!history.has(key)) history.set(key, { undo: [], redo: [] });
  return history.get(key)!;
}
function commit(next: Line, message = "") {
  const h = stack();
  h.undo.push(line.value);
  if (h.undo.length > 100) h.undo.shift();
  h.redo = [];
  lines.value = { ...lines.value, [current.value]: next };
  say(message);
}
function undo() {
  const h = stack();
  const previous = h.undo.pop();
  if (!previous) return;
  h.redo.push(line.value);
  lines.value = { ...lines.value, [current.value]: previous };
  say(t("app.journeys.undone"));
}
function redo() {
  const h = stack();
  const next = h.redo.pop();
  if (!next) return;
  h.undo.push(line.value);
  lines.value = { ...lines.value, [current.value]: next };
  say(t("app.journeys.redone"));
}
const canUndo = computed(() => {
  void lines.value;
  return (history.get(current.value)?.undo.length ?? 0) > 0;
});
const canRedo = computed(() => {
  void lines.value;
  return (history.get(current.value)?.redo.length ?? 0) > 0;
});
function say(message: string, bad = false) {
  live.value = message;
  liveBad.value = bad;
}

// Insertion d'une étape ou d'un aiguillage : après la station choisie ; sans choix, avant le récapitulatif.
function defaultPlace(): Place {
  if (selected.value && find(line.value, selected.value)) {
    const item = find(line.value, selected.value)!;
    if (item.kind === "step" && item.step === "summary") {
      const before = line.value[line.value.length - 2];
      return before ? { after: before.id } : { start: true };
    }
    return { after: selected.value };
  }
  // Voie choisie (« <aiguillage>/<n> » ou « …/otherwise ») : au début de cette voie, sans glisser (clavier, toucher).
  const slash = selected.value?.lastIndexOf("/") ?? -1;
  if (selected.value && slash > 0 && find(line.value, selected.value.slice(0, slash)))
    return placeOf(`into:${selected.value.slice(0, slash)}:${selected.value.slice(slash + 1)}`);
  const summaryIndex = line.value.findIndex((i) => i.kind === "step" && i.step === "summary");
  const before = line.value[(summaryIndex < 0 ? line.value.length : summaryIndex) - 1];
  return before ? { after: before.id } : { start: true };
}
function newItem(step: string): LineItem {
  if (step !== "branch") return { kind: "step", id: newId(line.value, step), step };
  const field = branchableFields(fields.value)[0];
  const condition = field
    ? ({ source: "answer", field: field.key } as const)
    : ({ source: "fact", fact: BRANCH_FACTS[0] } as const);
  return {
    kind: "branch",
    id: newId(line.value, "branch"),
    condition,
    lanes: [{ equals: firstValue(condition, fields.value), items: [] }],
    otherwise: [],
  };
}
function add(step: string, place: Place = defaultPlace()) {
  const item = newItem(step);
  commit(
    insert(line.value, place, item),
    t("app.journeys.added", { step: itemLabel(t, item, fields.value) }),
  );
  selected.value = item.id;
  // Sans défilement : un ajout à la palette (au doigt) ou par glisser-déposer garde la page en place ; l'ajout au
  // clavier amène lui-même la station à l'écran (addFromPalette).
  void nextTick(() => focusItem(item.id, true));
  if (item.kind === "step") props.twin?.show(item.step);
}
// Ajout depuis la palette. Au doigt ou à la souris (clic : detail > 0), la palette reste sous le doigt : en une colonne
// (iPad, ≤ 1181 px), elle est SOUS la ligne, qui s'allonge ; la page défile d'autant (comme l'ancrage de défilement du
// navigateur, que WebKit n'a pas). La nouvelle station prend le focus SANS défilement (preventScroll, add) : sinon
// WebKit, en deux colonnes, fait défiler la page vers elle et la palette saute (43 à 125 px, réel de la revue de code sur
// 191948c7) ; la compensation ne mesure alors plus que l'allongement de la ligne (nul en deux colonnes, la palette est
// à côté). Au clavier (Entrée, Espace : detail = 0), le regard suit le focus : la nouvelle station est amenée à l'écran
// (block « nearest », recalage sous ce qui est collé), sans compensation.
const palettePanel = ref<HTMLElement | null>(null);
function addFromPalette(step: string, pointer: boolean) {
  const before = palettePanel.value?.getBoundingClientRect().top ?? 0;
  add(step);
  void nextTick(() => {
    if (!pointer) {
      const station = treeItems().find((el) => el.dataset.id === selected.value);
      if (!station) return;
      station.scrollIntoView({ block: "nearest", behavior: "instant" });
      // Recalage MESURÉ (WebKit n'applique pas toujours scroll-margin à un nœud SVG) : la station finit entièrement sous
      // ce qui est collé en haut de l'écran (barre du haut, bandeau de démonstration), 8 px plus bas.
      const stuck = Math.max(
        0,
        ...[...window.document.querySelectorAll<HTMLElement>("body.app .topbar, .seuil-demo-banner")].map(
          (el) =>
            ["sticky", "fixed"].includes(getComputedStyle(el).position)
              ? el.getBoundingClientRect().bottom
              : 0,
        ),
      );
      const top = station.getBoundingClientRect().top;
      if (top < stuck + 8) window.scrollBy({ top: top - stuck - 8, behavior: "instant" });
      return;
    }
    const delta = (palettePanel.value?.getBoundingClientRect().top ?? 0) - before;
    // Défilement en pixels entiers (WebKit, Firefox) : arrondi, l'écart restant est inférieur au demi-pixel.
    if (Math.abs(delta) >= 1) window.scrollBy({ top: Math.round(delta), behavior: "instant" });
  });
}
function removeItem(id: string) {
  const item = find(line.value, id);
  if (!item) return;
  if (item.kind === "step" && REQUIRED_STEPS.includes(item.step)) {
    say(t("app.journeys.required", { step: stepLabel(t, item.step) }), true);
    return;
  }
  const order = flatten(line.value).map((i) => i.id);
  const neighbour = order[order.indexOf(id) - 1] ?? null;
  commit(remove(line.value, id), t("app.journeys.removed", { step: itemLabel(t, item, fields.value) }));
  inspecting.value = false;
  selected.value = neighbour;
  void nextTick(() => neighbour && focusItem(neighbour));
}
function moveItem(id: string, delta: -1 | 1) {
  if (!canMove(line.value, id, delta)) return;
  const item = find(line.value, id)!;
  commit(move(line.value, id, delta), t("app.journeys.moved", { step: itemLabel(t, item, fields.value) }));
  void nextTick(() => focusItem(id));
}
function updateItem(next: LineItem) {
  commit(update(line.value, next.id, () => next));
}

// ---------- Glisser-déposer (souris, doigt) ----------
const dragging = ref<string | null>(null);
const hot = ref<string | null>(null);
function dropTarget(event: PointerEvent): string | null {
  const element =
    window.document.elementFromPoint?.(event.clientX, event.clientY) ?? (event.target as Element | null);
  return element?.closest?.("[data-drop]")?.getAttribute("data-drop") ?? null;
}
function placeOf(drop: string): Place {
  if (drop.startsWith("after:")) return { after: drop.slice(6) };
  const [, id, lane] = drop.split(":");
  return { into: id, lane: lane === "otherwise" ? "otherwise" : Number(lane) };
}
function startDrag(step: string) {
  dragging.value = step;
  say(
    t("app.journeys.drag_start", {
      step: step === "branch" ? t("app.journeys.add_branch") : stepLabel(t, step),
    }),
  );
  const onMove = (event: PointerEvent) => (hot.value = dropTarget(event));
  const onUp = (event: PointerEvent) => {
    const drop = dropTarget(event);
    window.removeEventListener("pointermove", onMove);
    window.removeEventListener("pointerup", onUp);
    window.removeEventListener("keydown", onEscape, true);
    const what = dragging.value;
    dragging.value = null;
    hot.value = null;
    if (what && drop) add(what, placeOf(drop));
    else say(t("app.journeys.drag_cancelled"));
  };
  const onEscape = (event: KeyboardEvent) => {
    if (event.key !== "Escape") return;
    event.stopPropagation();
    window.removeEventListener("pointermove", onMove);
    window.removeEventListener("pointerup", onUp);
    window.removeEventListener("keydown", onEscape, true);
    dragging.value = null;
    hot.value = null;
    say(t("app.journeys.drag_cancelled"));
  };
  window.addEventListener("pointermove", onMove);
  window.addEventListener("pointerup", onUp);
  window.addEventListener("keydown", onEscape, true);
}

// ---------- Clavier (arbre ARIA de la ligne) ----------
const lineBox = ref<HTMLElement | null>(null);
function treeItems(): HTMLElement[] {
  return [...(lineBox.value?.querySelectorAll<HTMLElement>("[role=treeitem]") ?? [])];
}
function focusItem(id: string, preventScroll = false) {
  treeItems()
    .find((el) => el.dataset.id === id)
    ?.focus({ preventScroll });
}
function selectItem(id: string, open = false) {
  selected.value = id;
  focusItem(id);
  const item = find(line.value, id);
  if (item?.kind === "step") props.twin?.show(item.step);
  if (open) inspecting.value = true;
}
function onLineKeydown(event: KeyboardEvent) {
  const items = treeItems();
  const at = items.findIndex((el) => el === window.document.activeElement);
  const id = at >= 0 ? items[at].dataset.id! : selected.value;
  if (event.altKey && (event.key === "ArrowUp" || event.key === "ArrowDown")) {
    if (id) moveItem(id, event.key === "ArrowUp" ? -1 : 1);
  } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    const next = items[Math.min(Math.max(at + (event.key === "ArrowDown" ? 1 : -1), 0), items.length - 1)];
    if (next) selectItem(next.dataset.id!);
  } else if (event.key === "Home" && items[0]) selectItem(items[0].dataset.id!);
  else if (event.key === "End" && items.length) selectItem(items[items.length - 1].dataset.id!);
  else if (event.key === "Enter" || event.key === " ") {
    if (id) selectItem(id, true);
  } else if (event.key === "Delete" || event.key === "Backspace") {
    if (id) removeItem(id);
  } else return;
  event.preventDefault();
}
function onKeydown(event: KeyboardEvent) {
  const target = event.target;
  if (target instanceof HTMLElement && target.matches("input, select, textarea")) return;
  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "z") {
    event.preventDefault();
    if (event.shiftKey) redo();
    else undo();
  }
}
onMounted(() => window.addEventListener("keydown", onKeydown));
onBeforeUnmount(() => window.removeEventListener("keydown", onKeydown));

// ---------- Visiteur suivi, chemins, durées ----------
const personaConditions = computed(() => {
  const seen = new Map<string, { source: "answer" | "fact"; key: string; values: JourneyValue[] }>();
  for (const item of flatten(line.value)) {
    if (item.kind !== "branch") continue;
    const source = item.condition.source;
    const key =
      source === "answer"
        ? (item.condition as { field: string }).field
        : (item.condition as { fact: string }).fact;
    const entry = seen.get(`${source}:${key}`) ?? { source, key, values: [] };
    const values = item.lanes.some((l) => typeof l.equals === "boolean")
      ? [true, false]
      : item.lanes.map((l) => l.equals);
    values.forEach((v) => !entry.values.includes(v) && entry.values.push(v));
    seen.set(`${source}:${key}`, entry);
  }
  return [...seen.values()];
});
function setPersona(source: "answer" | "fact", key: string, raw: string) {
  const bag = source === "answer" ? "answers" : "facts";
  const next: Persona = { answers: { ...persona.value.answers }, facts: { ...persona.value.facts } };
  if (raw === "") delete next[bag][key];
  else next[bag][key] = raw === "true" ? true : raw === "false" ? false : raw;
  persona.value = next;
}
function personaValue(source: "answer" | "fact", key: string): string {
  const value = (source === "answer" ? persona.value.answers : persona.value.facts)[key];
  return value === undefined ? "" : String(value);
}
const litResult = computed(() => {
  try {
    return { steps: stepsFor(document.value, persona.value), error: false };
  } catch {
    return { steps: [], error: true };
  }
});
const litSteps = computed(() => litResult.value.steps);
const pathError = computed(() => litResult.value.error);
const lit = computed(() => new Set(litSteps.value.map((n) => n.id)));
const paths = computed(() => {
  try {
    return allPaths(document.value).map((p) => {
      const path = formSkipped.value ? p.path.filter((s) => s !== "form") : p.path;
      return { ...p, path, seconds: seconds(path) };
    });
  } catch {
    return [];
  }
});
function personaSentence(p: Persona): string {
  const parts = personaConditions.value.flatMap((c) => {
    const value = (c.source === "answer" ? p.answers : p.facts)[c.key];
    const condition =
      c.source === "answer"
        ? ({ source: "answer", field: c.key } as const)
        : ({ source: "fact", fact: c.key } as const);
    return value === undefined
      ? [t("app.journeys.persona_otherwise", { question: conditionLabel(t, condition, fields.value) })]
      : [`${conditionLabel(t, condition, fields.value)} : ${valueLabel(t, condition, value, fields.value)}`];
  });
  return parts.join(" · ") || t("app.journeys.persona_any");
}
function choosePath(p: Persona) {
  persona.value = {
    answers: { ...p.answers },
    facts: { ...p.facts, policy_due: persona.value.facts.policy_due ?? false },
  };
}
const sameAsPersona = (p: Persona) =>
  personaConditions.value.every(
    (c) =>
      (c.source === "answer" ? p.answers : p.facts)[c.key] ===
      (c.source === "answer" ? persona.value.answers : persona.value.facts)[c.key],
  );

// ---------- Garde-fous : erreurs du serveur (validateur), mises en phrases ----------
let validateTimer: number | undefined;
watch(document, (doc) => {
  window.clearTimeout(validateTimer);
  if (!current.value) return;
  const type = current.value;
  validateTimer = window.setTimeout(() => {
    void validateJourney(type, doc)
      .then((errors) => {
        if (type === current.value) serverErrors.value = errors;
      })
      .catch(() => undefined);
  }, 300);
});
const errorSentences = computed(() => [
  ...new Set(
    serverErrors.value.map((e) =>
      errorSentence(t, e, { fields: fields.value, line: line.value, exists: (k) => te(k) }),
    ),
  ),
]);

// ---------- Jumeau : chaque changement du brouillon est poussé ----------
watch(
  [document, current],
  () => {
    if (!current.value) return;
    // Appel d'une méthode du jumeau (pas une mutation de la prop ; « push » trompe vue/no-mutating-props).
    const handle: TwinHandle | null = props.twin;
    handle?.push("journeys", { types: { [current.value]: document.value } });
  },
  { deep: true },
);
watch(isDirty, (dirty) => emit("dirty", dirty), { immediate: true });

// ---------- Enregistrement (le brouillon de CE type) ----------
// Résultat d'une écriture du brouillon (enregistrement, reprise) : 409 → bandeau « modifié par », 422 → phrases ;
// dans les deux cas le brouillon local reste tel quel.
function refused(type: string, result: Exclude<DraftWrite, { ok: true }>, message: string) {
  if ("stale" in result) {
    stale.value = { ...stale.value, [type]: result.stale };
    say(staleSentence(result.stale), true);
  } else {
    serverErrors.value = result.errors;
    say(message, true);
  }
}
function adopt(
  type: string,
  draft: { document: JourneyDocument; sha256: string | null; updated_at: string | null },
) {
  tokens.value = { ...tokens.value, [type]: draftToken(draft) };
  const nextStale = { ...stale.value };
  delete nextStale[type];
  stale.value = nextStale;
}
async function save(): Promise<boolean> {
  if (!current.value) return false;
  const type = current.value;
  const doc = document.value;
  saving.value = true;
  try {
    const result = await saveDraft(type, doc, tokens.value[type] ?? null);
    if (!result.ok) {
      refused(type, result, t("app.journeys.save_refused"));
      return false;
    }
    adopt(type, result.draft);
    savedJson.value = { ...savedJson.value, [type]: JSON.stringify(doc) };
    serverErrors.value = [];
    say(t("app.journeys.saved"));
    emit("saved");
    return true;
  } catch {
    say(t("app.journeys.save_failed"), true);
    return false;
  } finally {
    saving.value = false;
  }
}
const staleNow = computed(() => stale.value[current.value] ?? null);
function staleSentence(info: StaleDraft): string {
  const zone = props.siteTimeZone || appTimeZone();
  let time: string;
  try {
    time = formatTimeInZone(info.modified_at, String(uiLocale.value), zone);
  } catch {
    time = "";
  }
  return t("app.journeys.stale", { who: info.modified_by, time });
}
// Recharger : relit le brouillon du serveur pour CE type seulement (les autres types gardent leurs changements).
async function reloadType() {
  const type = current.value;
  try {
    const fresh = (await listJourneys(props.site)).visitor_types.find((r) => r.public_id === type);
    if (!fresh) return;
    rawRows.value = rawRows.value.map((r) => (r.public_id === type ? fresh : r));
    let next: Line = [];
    const refusedTypes = new Set(uneditableTypes.value);
    try {
      next = toLine(fresh.draft.document);
      refusedTypes.delete(type);
    } catch (e) {
      if (!(e instanceof UneditableJourney)) throw e;
      refusedTypes.add(type);
    }
    uneditableTypes.value = refusedTypes;
    lines.value = { ...lines.value, [type]: next };
    savedJson.value = { ...savedJson.value, [type]: JSON.stringify(toDocument(next)) };
    history.delete(type);
    adopt(type, fresh.draft);
    serverErrors.value = [];
    say(t("app.journeys.reloaded"));
  } catch {
    say(t("app.journeys.save_failed"), true);
  }
}
// Versions figées du type, et reprise de l'une d'elles comme brouillon (même contrôle de concurrence).
const versionsOpen = ref(false);
const versions = ref<JourneyVersionSummary[]>([]);
async function openVersions() {
  versionsOpen.value = !versionsOpen.value;
  if (!versionsOpen.value || !current.value) return;
  try {
    versions.value = await listVersions(current.value);
  } catch {
    versions.value = [];
    say(t("app.journeys.save_failed"), true);
  }
}
function versionLabel(v: JourneyVersionSummary): string {
  const when = v.frozen_at
    ? formatInZone(v.frozen_at, String(uiLocale.value), props.siteTimeZone || appTimeZone())
    : "";
  return t("app.journeys.version_label", { n: v.number, when });
}
// Confirmation avant de reprendre (décision Axionyx, comme M1) : reprendre remplace le brouillon CÔTÉ SERVEUR,
// Ctrl+Z ne défait que le local. Ne s'ouvre que si le brouillon diffère de la version ; Échap ou Annuler n'envoient rien.
const restoring = ref<{ version: JourneyVersionSummary; before: string[]; after: string[] } | null>(null);
function normalized(doc: JourneyDocument): string {
  try {
    return JSON.stringify(toDocument(toLine(doc)));
  } catch {
    return JSON.stringify(doc);
  }
}
function personaPath(doc: JourneyDocument): string[] {
  try {
    return pathFor(doc, persona.value);
  } catch {
    return [];
  }
}
async function askRestore(v: JourneyVersionSummary) {
  const type = current.value;
  let doc: JourneyDocument;
  const cached = versionCache.value[v.id];
  try {
    doc = cached && cached !== "failed" ? cached : (await getVersion(type, v.id)).document;
    versionCache.value = { ...versionCache.value, [v.id]: doc };
  } catch {
    say(t("app.journeys.save_failed"), true);
    return;
  }
  if (type !== current.value) return;
  if (normalized(doc) === JSON.stringify(document.value)) {
    say(t("app.journeys.restore_same", { n: v.number }));
    return;
  }
  restoring.value = { version: v, before: personaPath(document.value), after: personaPath(doc) };
}
function confirmRestore() {
  const pending = restoring.value;
  restoring.value = null;
  if (pending) void restore(pending.version);
}
async function restore(v: JourneyVersionSummary) {
  const type = current.value;
  try {
    const result = await restoreVersion(type, v.id, tokens.value[type] ?? null);
    if (!result.ok) {
      refused(type, result, t("app.journeys.restore_refused"));
      return;
    }
    let next: Line = [];
    try {
      next = toLine(result.draft.document);
    } catch (e) {
      if (!(e instanceof UneditableJourney)) throw e;
    }
    commit(next);
    savedJson.value = { ...savedJson.value, [type]: JSON.stringify(toDocument(next)) };
    adopt(type, result.draft);
    serverErrors.value = [];
    say(t("app.journeys.restored", { n: v.number }));
  } catch {
    say(t("app.journeys.save_failed"), true);
  }
}
defineExpose({ save, isDirty });

function chooseType(id: string) {
  // Le message « type demandé inconnu » ne vaut plus une fois un type choisi (regeste du 08/12 06h52, mineur).
  if (unknownType.value) say("");
  unknownType.value = "";
  current.value = id;
  selected.value = null;
  inspecting.value = false;
  persona.value = { answers: {}, facts: {} };
  serverErrors.value = [];
  versionsOpen.value = false;
  restoring.value = null;
}
// Cible de la barre de plein écran de la coquille G3 (relue à chaque bascule de `full`).
const FULL_BAR_SLOT = "#studio-full-bar-slot";
const slotExists = ref(false);
// Présence de la cible lue APRÈS le rendu (flush « post ») : la coquille la rend dans le même rendu que full=true.
const readSlot = () => (slotExists.value = !!window.document.querySelector(FULL_BAR_SLOT));
watch(() => [props.full, props.comparing], readSlot, { flush: "post" });
onMounted(readSlot);
const selectedItem = computed(() => (selected.value ? find(line.value, selected.value) : null));
</script>

<template>
  <div class="journeys" data-testid="journeys-tab">
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <template v-else-if="rows.length">
      <section class="journeys__main panel" :aria-label="t('app.journeys.line_section')">
        <label class="journeys__type">
          <span class="label">{{ t("app.journeys.type_label") }}</span>
          <select
            class="journeys-select"
            data-testid="journey-type"
            :value="current"
            @change="chooseType(($event.target as HTMLSelectElement).value)"
          >
            <option v-for="r in rows" :key="r.public_id" :value="r.public_id">{{ r.name }}</option>
          </select>
        </label>
        <div
          class="journeys__persona"
          role="group"
          :aria-label="t('app.journeys.persona_label')"
          data-testid="journey-persona"
        >
          <label v-for="c in personaConditions" :key="`${c.source}:${c.key}`" class="journeys__persona-field">
            <span>{{
              conditionLabel(
                t,
                c.source === "answer" ? { source: "answer", field: c.key } : { source: "fact", fact: c.key },
                fields,
              )
            }}</span>
            <select
              class="journeys-select"
              :data-persona="`${c.source}:${c.key}`"
              :value="personaValue(c.source, c.key)"
              @change="setPersona(c.source, c.key, ($event.target as HTMLSelectElement).value)"
            >
              <option value="">{{ t("app.journeys.persona_unset") }}</option>
              <option v-for="v in c.values" :key="String(v)" :value="String(v)">
                {{
                  valueLabel(
                    t,
                    c.source === "answer"
                      ? { source: "answer", field: c.key }
                      : { source: "fact", fact: c.key },
                    v,
                    fields,
                  )
                }}
              </option>
            </select>
          </label>
          <label class="check journeys-check">
            <input
              type="checkbox"
              data-persona="fact:policy_due"
              :checked="persona.facts.policy_due === true"
              @change="
                setPersona('fact', 'policy_due', ($event.target as HTMLInputElement).checked ? 'true' : '')
              "
            />
            {{ t("app.journeys.persona_policy_due") }}
          </label>
        </div>
        <div class="journeys__tools">
          <button
            type="button"
            class="button button--ghost journeys-button"
            :disabled="!canUndo"
            @click="undo"
          >
            {{ t("app.journeys.undo") }}
          </button>
          <button
            type="button"
            class="button button--ghost journeys-button"
            :disabled="!canRedo"
            @click="redo"
          >
            {{ t("app.journeys.redo") }}
          </button>
          <!-- La coquille du lot 4 (G, 8a4999ac) n'appelle pas save() (elle ignore @dirty et relit sur @saved) : l'onglet
               garde son propre bouton d'enregistrement. save() et isDirty restent exposés (contrat §8) pour le jour où la
               coquille portera l'état « Enregistré ». -->
          <button
            type="button"
            class="button journeys-button"
            data-testid="journey-save"
            :disabled="!isDirty || saving"
            @click="save"
          >
            {{ t("app.journeys.save") }}
          </button>
        </div>
        <!-- Comparer : en plein écran, le bandeau va dans la barre de la coquille (#studio-full-bar-slot, contrat §8.1) ;
             hors plein écran, il reste ici. La coquille crée la cible dans le même rendu que full=true (contrôle lot4
             eae464db) : sa présence est lue APRÈS le rendu (watch flush « post »), et le Teleport n'est créé qu'une fois
             la cible là (`defer` en plus : cible résolue après le rendu). Pas de bascule `disabled` : Vue ne relit la
             cible qu'au montage, une cible absente au montage casserait le déplacement. Cible absente : bandeau sur
             place, sans erreur. À la sortie, le Teleport est démonté avec son contenu : aucun nœud laissé à la coquille. -->
        <Teleport v-if="comparing && full && slotExists" defer :to="FULL_BAR_SLOT">
          <JourneysCompareStrip
            :published="publishedDocument"
            :pending="publishedPending"
            :draft="document"
            :persona="persona"
            @show="(screen) => twin?.show(screen)"
          />
        </Teleport>
        <JourneysCompareStrip
          v-else-if="comparing"
          :published="publishedDocument"
          :pending="publishedPending"
          :draft="document"
          :persona="persona"
          @show="(screen) => twin?.show(screen)"
        />
        <div
          v-if="staleNow"
          class="flash flash--alert journeys-stale"
          role="alert"
          data-testid="journey-stale"
        >
          <span>{{ staleSentence(staleNow) }}</span>
          <button type="button" class="button button--ghost journeys-button" @click="reloadType">
            {{ t("app.journeys.reload") }}
          </button>
        </div>
        <p v-if="uneditable" class="flash flash--alert">{{ t("app.journeys.uneditable") }}</p>
        <div ref="lineBox" class="journeys__line" @keydown="onLineKeydown">
          <JourneyLine
            :line="line"
            :fields="fields"
            :form-skipped="formSkipped"
            :selected="selected"
            :lit="lit"
            :dragging="dragging !== null"
            :hot="hot"
            @select="(id) => selectItem(id, true)"
          />
        </div>
        <p
          class="journeys__live"
          :class="{ 'journeys__live--bad': liveBad }"
          aria-live="polite"
          data-testid="journey-live"
        >
          {{ live }}
        </p>
      </section>
      <aside class="journeys__side" :aria-label="t('app.journeys.side_label')">
        <section ref="palettePanel" class="panel">
          <h2>{{ t("app.journeys.palette_title") }}</h2>
          <p class="muted small">{{ t("app.journeys.palette_hint") }}</p>
          <StepPalette
            :steps="paletteSteps(fields, line)"
            :can-branch="true"
            @add="(step, pointer) => addFromPalette(step, pointer)"
            @drag="(step) => startDrag(step)"
          />
        </section>
        <StationInspector
          v-if="inspecting && selectedItem"
          :item="selectedItem"
          :fields="fields"
          :can-up="canMove(line, selectedItem.id, -1)"
          :can-down="canMove(line, selectedItem.id, 1)"
          @update="updateItem"
          @remove="removeItem(selectedItem.id)"
          @move="(delta) => moveItem(selectedItem!.id, delta)"
          @close="inspecting = false"
        />
        <section class="panel" data-testid="journey-checks">
          <h2>{{ t("app.journeys.checks_title") }}</h2>
          <p v-if="!errorSentences.length && !pathError" class="journeys-checks journeys-checks--ok">
            {{ t("app.journeys.checks_ok") }}
          </p>
          <ul v-else class="journeys-checks journeys-checks--warn">
            <li v-for="sentence in errorSentences" :key="sentence">{{ sentence }}</li>
            <li v-if="pathError && !errorSentences.length">{{ t("journey.errors.malformed") }}</li>
          </ul>
        </section>
        <section class="panel">
          <button
            type="button"
            class="button button--ghost journeys-button"
            data-testid="journey-versions-open"
            :aria-expanded="versionsOpen"
            @click="openVersions"
          >
            {{ t("app.journeys.versions_open") }}
          </button>
          <div v-if="versionsOpen" class="journeys-paths" data-testid="journey-versions">
            <p v-if="!versions.length" class="muted small">{{ t("app.journeys.versions_none") }}</p>
            <button
              v-for="v in versions"
              :key="v.id"
              type="button"
              class="journeys-path"
              :data-version="v.id"
              @click="askRestore(v)"
            >
              <span>{{ versionLabel(v) }}</span>
              <b>{{ t("app.journeys.version_restore") }}</b>
            </button>
          </div>
        </section>
        <FocusPanel
          v-if="restoring"
          :title="t('app.journeys.restore_title', { n: restoring.version.number })"
          testid="journey-restore-confirm"
          @cancel="restoring = null"
        >
          <p>{{ t("app.journeys.restore_intro") }}</p>
          <p>
            <strong>{{ t("app.journeys.restore_before") }}</strong>
            <span data-testid="journey-restore-before">{{
              restoring.before.map((s) => stepLabel(t, s)).join(" › ")
            }}</span>
          </p>
          <p>
            <strong>{{ t("app.journeys.restore_after") }}</strong>
            <span data-testid="journey-restore-after">{{
              restoring.after.map((s) => stepLabel(t, s)).join(" › ")
            }}</span>
          </p>
          <div class="journeys-inspector__actions">
            <button
              type="button"
              class="button button--ghost journeys-button"
              data-testid="journey-restore-cancel"
              @click="restoring = null"
            >
              {{ t("app.journeys.restore_cancel") }}
            </button>
            <button
              type="button"
              class="button journeys-button"
              data-testid="journey-restore-ok"
              @click="confirmRestore"
            >
              {{ t("app.journeys.restore_ok") }}
            </button>
          </div>
        </FocusPanel>
        <section class="panel" data-testid="journey-paths">
          <h2>{{ t("app.journeys.paths_title", { n: paths.length }) }}</h2>
          <div class="journeys-paths">
            <button
              v-for="(p, i) in paths"
              :key="i"
              type="button"
              class="journeys-path"
              :aria-pressed="sameAsPersona(p.persona)"
              @click="choosePath(p.persona)"
            >
              <em>{{ personaSentence(p.persona) }}</em>
              <span>{{ p.path.map((s) => stepLabel(t, s)).join(" › ") }}</span>
              <b>{{ t("app.journeys.duration", { n: Math.round(p.seconds / 6) / 10 }) }}</b>
            </button>
          </div>
          <p class="muted small">{{ t("app.journeys.duration_hint") }}</p>
        </section>
      </aside>
    </template>
    <p v-else-if="!loadError" class="muted">{{ t("app.journeys.loading") }}</p>
  </div>
</template>
