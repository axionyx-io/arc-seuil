<script setup lang="ts">
// Réglages de la station choisie (V2-14), dans un panneau ouvert sur place (FocusPanel : focus, Échap, retour au point
// de départ). Document à signer : choix des documents ; aiguillage : question, valeurs de ses voies, « sinon ».
import { computed } from "vue";
import { useI18n } from "vue-i18n";
import FocusPanel from "@/app/components/FocusPanel.vue";
import type { JourneyCondition, JourneyValue } from "@/lib/journey";
import {
  BRANCH_FACTS,
  LOCALES,
  POLICY_DOCUMENTS,
  branchableFields,
  firstValue,
  type LineItem,
  type TypeField,
} from "./model";
import { conditionLabel, itemLabel, valueLabel } from "./labels";

const props = defineProps<{ item: LineItem; fields: TypeField[]; canUp: boolean; canDown: boolean }>();
const emit = defineEmits<{
  update: [item: LineItem];
  remove: [];
  move: [delta: -1 | 1];
  close: [];
}>();
const { t } = useI18n();

const title = computed(() => itemLabel(t, props.item, props.fields));
const documents = computed<string[]>(() =>
  props.item.kind === "step" && Array.isArray(props.item.settings?.documents)
    ? (props.item.settings!.documents as string[])
    : [],
);
function toggleDocument(doc: string, on: boolean) {
  if (props.item.kind !== "step") return;
  const next = on ? [...documents.value, doc] : documents.value.filter((d) => d !== doc);
  const settings = { ...(props.item.settings ?? {}) };
  if (next.length) settings.documents = POLICY_DOCUMENTS.filter((d) => next.includes(d));
  else delete settings.documents;
  emit("update", {
    ...props.item,
    ...(Object.keys(settings).length ? { settings } : { settings: undefined }),
  });
}

// Conditions possibles : questions oui/non ou liste du type, puis faits du contexte.
const conditions = computed(() => [
  ...branchableFields(props.fields).map((f) => ({
    key: `answer:${f.key}`,
    condition: { source: "answer", field: f.key } as JourneyCondition,
  })),
  ...BRANCH_FACTS.map((fact) => ({
    key: `fact:${fact}`,
    condition: { source: "fact", fact } as JourneyCondition,
  })),
]);
const conditionKey = (c: JourneyCondition) =>
  c.source === "answer" ? `answer:${c.field}` : `fact:${c.fact}`;
function values(condition: JourneyCondition): JourneyValue[] {
  if (condition.source === "fact") return condition.fact === "locale" ? [...LOCALES] : [true, false];
  const field = props.fields.find((f) => f.key === condition.field);
  return field?.kind === "list" ? field.options.map((o) => o.value) : [true, false];
}
function setCondition(key: string) {
  if (props.item.kind !== "branch") return;
  const condition = conditions.value.find((c) => c.key === key)?.condition;
  if (!condition) return;
  const value = firstValue(condition, props.fields);
  emit("update", {
    ...props.item,
    condition,
    lanes: [{ equals: value, items: props.item.lanes[0]?.items ?? [] }],
  });
}
function setLaneValue(index: number, raw: string) {
  if (props.item.kind !== "branch") return;
  const value = values(props.item.condition).find((v) => String(v) === raw);
  if (value === undefined) return;
  const lanes = props.item.lanes.map((lane, i) => (i === index ? { ...lane, equals: value } : lane));
  emit("update", { ...props.item, lanes });
}
const freeValues = computed(() =>
  props.item.kind === "branch"
    ? values(props.item.condition).filter(
        (v) => !(props.item as { lanes: { equals: JourneyValue }[] }).lanes.some((l) => l.equals === v),
      )
    : [],
);
function addLane() {
  if (props.item.kind !== "branch" || !freeValues.value.length) return;
  emit("update", { ...props.item, lanes: [...props.item.lanes, { equals: freeValues.value[0], items: [] }] });
}
function removeLane(index: number) {
  if (props.item.kind !== "branch" || props.item.lanes.length < 2) return;
  emit("update", { ...props.item, lanes: props.item.lanes.filter((_, i) => i !== index) });
}
</script>

<template>
  <FocusPanel :title="title" testid="journey-inspector" @cancel="emit('close')">
    <template v-if="item.kind === 'step' && item.step === 'policy'">
      <fieldset class="journeys-inspector__group">
        <legend>{{ t("app.journeys.documents_label") }}</legend>
        <p class="muted small">{{ t("app.journeys.documents_hint") }}</p>
        <label v-for="doc in POLICY_DOCUMENTS" :key="doc" class="check journeys-check">
          <input
            type="checkbox"
            :checked="documents.includes(doc)"
            :data-document="doc"
            @change="toggleDocument(doc, ($event.target as HTMLInputElement).checked)"
          />
          {{ t(`app.journeys.documents.${doc}`) }}
        </label>
      </fieldset>
    </template>
    <template v-else-if="item.kind === 'branch'">
      <div class="field">
        <label for="journey-condition">{{ t("app.journeys.condition_label") }}</label>
        <select
          id="journey-condition"
          class="journeys-select"
          :value="conditionKey(item.condition)"
          @change="setCondition(($event.target as HTMLSelectElement).value)"
        >
          <option v-for="c in conditions" :key="c.key" :value="c.key">
            {{ conditionLabel(t, c.condition, fields) }}
          </option>
        </select>
      </div>
      <div v-for="(lane, index) in item.lanes" :key="index" class="field journeys-inspector__lane">
        <label :for="`journey-lane-${index}`">{{ t("app.journeys.lane_value", { n: index + 1 }) }}</label>
        <select
          :id="`journey-lane-${index}`"
          class="journeys-select"
          :value="String(lane.equals)"
          @change="setLaneValue(index, ($event.target as HTMLSelectElement).value)"
        >
          <option v-for="v in values(item.condition)" :key="String(v)" :value="String(v)">
            {{ valueLabel(t, item.condition, v, fields) }}
          </option>
        </select>
        <button
          v-if="item.lanes.length > 1"
          type="button"
          class="button button--small button--ghost journeys-button"
          @click="removeLane(index)"
        >
          {{ t("app.journeys.lane_remove") }}
        </button>
      </div>
      <button
        v-if="freeValues.length"
        type="button"
        class="button button--small button--ghost journeys-button"
        @click="addLane"
      >
        {{ t("app.journeys.lane_add") }}
      </button>
      <p class="muted small">{{ t("app.journeys.otherwise_hint") }}</p>
    </template>
    <div class="journeys-inspector__actions">
      <button
        type="button"
        class="button button--small button--ghost journeys-button"
        :disabled="!canUp"
        @click="emit('move', -1)"
      >
        {{ t("app.journeys.move_up") }}
      </button>
      <button
        type="button"
        class="button button--small button--ghost journeys-button"
        :disabled="!canDown"
        @click="emit('move', 1)"
      >
        {{ t("app.journeys.move_down") }}
      </button>
      <button
        type="button"
        class="button button--small button--danger journeys-button"
        data-testid="journey-remove"
        @click="emit('remove')"
      >
        {{ t("app.journeys.remove") }}
      </button>
      <button type="button" class="button button--small journeys-button" @click="emit('close')">
        {{ t("app.journeys.close") }}
      </button>
    </div>
  </FocusPanel>
</template>
