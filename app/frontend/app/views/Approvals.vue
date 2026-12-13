<script setup lang="ts">
import { onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { useSessionStore } from "@/app/stores/session";
import { api, errorMessage } from "@/lib/api";
import { formatInZone } from "@/lib/datetime";
import LoadFailed from "@/components/LoadFailed.vue";
// « Approbations » (VIS-16) : visites en attente dont je suis l'approbateur (responsable de l'hôte, ou droit
// d'approuver). Approuver envoie les invitations ; refuser annule la visite et prévient l'hôte.
interface Approval {
  public_id: string;
  status: string;
  scheduled_at: string;
  duration_min: number;
  site: string;
  time_zone: string;
  host: string;
  visitor_type: string;
  visitors: number;
  purpose: string | null;
  series: boolean;
}
const { t, locale } = useI18n();
const session = useSessionStore();
const approvals = ref<Approval[] | null>(null);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const done = ref<string | null>(null);
async function load() {
  try {
    approvals.value = (await api<{ approvals: Approval[] }>("/app/approvals")).approvals;
    session.setApprovalsPending(approvals.value.length);
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
// Une décision à la fois : boutons désactivés pendant la requête (double clic, revue 30e52b7) ; décision déjà prise
// ailleurs → message nommé (409).
const busy = ref(false);
async function decide(approval: Approval, action: "approve" | "refuse") {
  if (busy.value) return;
  busy.value = true;
  error.value = null;
  try {
    await api(`/app/approvals/${approval.public_id}/${action}`, { method: "POST" });
    done.value = t("app.saved");
  } catch (e) {
    // Décision déjà prise ailleurs (409) : une information, pas une erreur ; la liste relue
    // ne la montre plus.
    if ((e as { status?: number }).status === 409) done.value = t("app.approvals.already_decided");
    else error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  } finally {
    busy.value = false;
  }
  await load();
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="approvals">
    <h1>{{ t("app.approvals.title") }}</h1>
    <p class="muted">{{ t("app.approvals.intro") }}</p>
    <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <p v-if="done" role="status" class="flash flash--notice">{{ done }}</p>
    <p v-if="approvals && !approvals.length" class="muted" data-testid="approvals-empty">
      {{ t("app.approvals.empty") }}
    </p>
    <ul v-if="approvals?.length" class="list">
      <li v-for="approval in approvals" :key="approval.public_id" data-testid="approval">
        <strong>{{ approval.host }}</strong> —
        {{ formatInZone(approval.scheduled_at, locale, approval.time_zone) }}, {{ approval.site }} ·
        {{ approval.visitor_type }} · {{ t("app.approvals.visitors", { count: approval.visitors }) }}
        <span v-if="approval.series" class="tag">{{ t("app.approvals.series") }}</span>
        <p v-if="approval.purpose" class="muted">{{ approval.purpose }}</p>
        <button
          type="button"
          class="button button--small"
          data-action="approve"
          :disabled="busy"
          @click="decide(approval, 'approve')"
        >
          {{ t("app.approvals.approve") }}
        </button>
        <button
          type="button"
          class="link"
          data-action="refuse"
          :disabled="busy"
          @click="decide(approval, 'refuse')"
        >
          {{ t("app.approvals.refuse") }}
        </button>
      </li>
    </ul>
  </section>
</template>
