<script setup lang="ts">
import { onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import LoadFailed from "@/components/LoadFailed.vue";
// Exports programmés (STA-06) : chaque semaine ou chaque mois, un e-mail porte un LIEN vers l'export de la période
// (jamais le fichier) ; le lien s'ouvre connecté, 7 jours et 3 fois au plus.
interface ScheduledExport {
  id: string;
  frequency: "weekly" | "monthly";
  site: string | null;
  last_run_at: string | null;
}
const props = defineProps<{ sites: { public_id: string; name: string }[] }>();
const { t } = useI18n();
const exports = ref<ScheduledExport[]>([]);
// Instance de démonstration seulement : « Envoyer maintenant » fait partir l'e-mail du lundi tout de suite (STA-06,
// simulation démo, consigne d'Axionyx du 27/11), marqué démonstration.
const demo = ref(false);
const sending = ref<string | null>(null); // export en cours d'envoi : bouton désactivé, « Envoi en cours… »
const draft = reactive({ frequency: "weekly", site: "" });
// Retour à côté du bouton (« Retirer » et « Ajouter » ne disaient rien) ; une ligne retirée
// quitte la liste, son retour s'affiche en tête de la liste.
const fb = useActionFeedback();
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
async function load() {
  try {
    const result = await api<{ scheduled_exports: ScheduledExport[]; demo?: boolean }>(
      "/app/scheduled_exports",
    );
    exports.value = result.scheduled_exports;
    demo.value = result.demo === true;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
async function add() {
  await fb.run(
    "add",
    () =>
      api("/app/scheduled_exports", {
        method: "POST",
        body: JSON.stringify({
          scheduled_export: { frequency: draft.frequency, site: draft.site || undefined },
        }),
      }),
    t("app.feedback.scheduled_added"),
  );
  await load();
}
async function remove(item: ScheduledExport) {
  fb.clear();
  try {
    await api(`/app/scheduled_exports/${item.id}`, { method: "DELETE" });
    fb.ok("list", t("app.feedback.scheduled_removed"));
  } catch (e) {
    fb.fail(`row:${item.id}`, e);
  }
  await load();
}
async function sendNow(item: ScheduledExport) {
  sending.value = item.id;
  fb.clear();
  try {
    await api(`/app/scheduled_exports/${item.id}/send_now`, { method: "POST" });
    fb.ok(`row:${item.id}`, t("app.stats.scheduled.demo_sent"));
    await load(); // relue après un envoi réussi seulement : un refus ne change rien à la liste
  } catch (e) {
    // Limite du serveur : 3 envois anticipés par 10 minutes ; message lisible avec le délai,
    // affiché à côté du bouton.
    if (e instanceof ApiError && e.status === 429) {
      const retry = (e.payload as { retry_after?: number } | null)?.retry_after;
      fb.failWith(
        `row:${item.id}`,
        t("app.stats.scheduled.demo_throttled", { minutes: Math.max(1, Math.ceil((retry ?? 600) / 60)) }),
      );
    } else fb.fail(`row:${item.id}`, e);
  } finally {
    sending.value = null;
  }
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="scheduled-exports">
    <h3>{{ t("app.stats.scheduled.title") }}</h3>
    <p class="muted">{{ t("app.stats.scheduled.intro") }}</p>
    <ActionFeedback :feedback="fb" at="list" />
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <ul class="list">
      <li v-for="item in exports" :key="item.id" data-testid="scheduled-export">
        {{ t(`app.stats.scheduled.${item.frequency}`) }} —
        {{ item.site ?? t("app.stats.scheduled.all_sites") }}
        <button
          v-if="demo"
          type="button"
          class="button button--small"
          data-action="send-now"
          :disabled="sending === item.id"
          :aria-busy="sending === item.id"
          @click="sendNow(item)"
        >
          {{
            sending === item.id
              ? t("app.stats.scheduled.demo_sending")
              : t("app.stats.scheduled.demo_send_now")
          }}
        </button>
        <button type="button" class="link" @click="remove(item)">{{ t("app.remove") }}</button>
        <ActionFeedback :feedback="fb" :at="`row:${item.id}`" />
      </li>
    </ul>
    <form class="filters" @submit.prevent="add">
      <label>
        {{ t("app.stats.scheduled.frequency") }}
        <select v-model="draft.frequency" name="scheduled_frequency">
          <option value="weekly">{{ t("app.stats.scheduled.weekly") }}</option>
          <option value="monthly">{{ t("app.stats.scheduled.monthly") }}</option>
        </select>
      </label>
      <label>
        {{ t("app.stats.scheduled.site") }}
        <select v-model="draft.site" name="scheduled_site">
          <option value="">{{ t("app.stats.scheduled.all_sites") }}</option>
          <option v-for="site in props.sites" :key="site.public_id" :value="site.public_id">
            {{ site.name }}
          </option>
        </select>
      </label>
      <button type="submit" class="button button--small">{{ t("app.stats.scheduled.add") }}</button>
      <ActionFeedback :feedback="fb" at="add" />
    </form>
  </section>
</template>
