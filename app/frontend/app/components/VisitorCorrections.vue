<script setup lang="ts">
import { computed, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import FocusPanel from "@/app/components/FocusPanel.vue";
import type { VisitorCorrectionRow } from "@/app/types";
import { formatInAppZone } from "@/lib/datetime";
// Point 2 de la fiche V2 : propositions « Corrections du visiteur » faites à la borne par une personne déjà venue. La
// borne n'écrit jamais la fiche ; ici, qui peut la modifier voit avant → après et choisit « Appliquer à la fiche » ou
// « Ignorer » (le serveur juge les droits ; le téléphone n'apparaît masqué et n'est pas appliqué sans le droit). Le
// serveur dit pour chaque ligne si « Appliquer » l'écrira (applicable) et sinon pourquoi (reason) : l'écran l'affiche
// tel quel, sans « Appliquer » quand aucune ligne ne l'est. Un nouvel e-mail APPLICABLE est signalé avant d'appliquer
// (invitations et QR iront à la nouvelle adresse) ; le message final nomme les champs réellement écrits.
const emit = defineEmits<{ (e: "applied"): void }>();
const { t, locale } = useI18n();
const corrections = ref<VisitorCorrectionRow[]>([]);
const open = ref(false);
const busy = ref<string | null>(null);
const message = ref<string | null>(null);
const error = ref<string | null>(null);
const pending = computed(() => corrections.value.length);

async function load() {
  try {
    const answer = await api<{ corrections?: VisitorCorrectionRow[] }>("/app/visitor_corrections");
    corrections.value = Array.isArray(answer?.corrections) ? answer.corrections : [];
  } catch {
    corrections.value = []; // sans droit ou en échec : pas de bandeau, le carnet reste utilisable
  }
}
function applicable(correction: VisitorCorrectionRow) {
  return correction.changes.some((c) => c.applicable);
}
function written(fields: string[] | undefined) {
  return (fields ?? []).map(label).join(", ");
}
function label(key: string) {
  return t(`app.visitor_corrections.fields.${key}`);
}
function value(key: string, raw: string | null) {
  // Rappels par SMS demandés à la borne (décision sur l'accord SMS) : accord posé par « Appliquer », si le numéro de la fiche
  // est joignable.
  if (key === "sms_reminders")
    return t(raw ? "app.visitor_corrections.sms_requested" : "app.visitor_corrections.sms_none");
  if (raw === null || raw === "") return t("app.visitor_corrections.empty");
  return key === "salutation" ? t(`app.visits.salutations.${raw}`) : raw;
}
function when(iso: string) {
  return formatInAppZone(iso, locale.value, { dateStyle: "short", timeStyle: "short" });
}
async function decide(correction: VisitorCorrectionRow, action: "apply" | "ignore") {
  error.value = null;
  message.value = null;
  if (
    action === "apply" &&
    correction.changes.some((c) => c.key === "email" && c.applicable) &&
    !window.confirm(t("app.visitor_corrections.email_warning"))
  )
    return;
  busy.value = correction.public_id;
  try {
    const result = await api<{ duplicate?: "removed" | "kept" | null; fields?: string[] }>(
      `/app/visitor_corrections/${encodeURIComponent(correction.public_id)}/${action}`,
      { method: "POST" },
    );
    corrections.value = corrections.value.filter((c) => c.public_id !== correction.public_id);
    message.value =
      action === "ignore"
        ? t("app.visitor_corrections.ignored")
        : !result?.fields?.length
          ? t("app.visitor_corrections.applied_none")
          : t(
              result.duplicate === "kept"
                ? "app.visitor_corrections.applied_duplicate"
                : "app.visitor_corrections.applied",
              { fields: written(result.fields) },
            );
    if (action === "apply") emit("applied");
    if (corrections.value.length === 0) open.value = false;
  } catch (e) {
    error.value = (e as { payload?: { message?: string } }).payload?.message ?? t("common.error");
  } finally {
    busy.value = null;
  }
}
onMounted(load);
defineExpose({ load });
</script>
<template>
  <div v-if="pending || message" class="visitor-corrections">
    <p v-if="pending" class="flash" role="status" data-testid="visitor-corrections-banner">
      <button type="button" class="button button--small" @click="open = true">
        {{ t("app.visitor_corrections.banner", { count: pending }) }}
      </button>
    </p>
    <p v-if="message" class="flash" role="status" data-testid="visitor-corrections-message">{{ message }}</p>
    <FocusPanel
      v-if="open"
      :title="t('app.visitor_corrections.title')"
      testid="visitor-corrections"
      @cancel="open = false"
    >
      <p class="muted">{{ t("app.visitor_corrections.intro") }}</p>
      <p v-if="error" class="error" role="alert" data-testid="visitor-corrections-error">{{ error }}</p>
      <article
        v-for="correction in corrections"
        :key="correction.public_id"
        class="visitor-correction"
        data-testid="visitor-correction"
      >
        <h4>{{ correction.visitor.name }}</h4>
        <p class="small muted">
          {{ t("app.visitor_corrections.at", { time: when(correction.created_at) }) }}
        </p>
        <dl class="visitor-correction__changes">
          <template v-for="change in correction.changes" :key="change.key">
            <dt>{{ label(change.key) }}</dt>
            <dd :data-field="change.key" :data-applicable="change.applicable ? 'yes' : 'no'">
              {{ value(change.key, change.before) }} → {{ value(change.key, change.after) }}
              <span v-if="!change.applicable" class="muted" data-testid="visitor-correction-not-applicable">
                {{ t(`app.visitor_corrections.not_applicable.${change.reason}`) }}</span
              >
            </dd>
          </template>
        </dl>
        <div class="actions">
          <button
            v-if="applicable(correction)"
            type="button"
            class="button button--small"
            :disabled="busy !== null"
            data-testid="visitor-correction-apply"
            @click="decide(correction, 'apply')"
          >
            {{ t("app.visitor_corrections.apply") }}
          </button>
          <button
            type="button"
            class="button button--small button--ghost"
            :disabled="busy !== null"
            data-testid="visitor-correction-ignore"
            @click="decide(correction, 'ignore')"
          >
            {{ t("app.visitor_corrections.ignore") }}
          </button>
        </div>
      </article>
      <button type="button" class="button button--small button--ghost" @click="open = false">
        {{ t("common.close") }}
      </button>
    </FocusPanel>
  </div>
</template>
