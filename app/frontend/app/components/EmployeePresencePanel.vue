<script setup lang="ts">
import { onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import LoadFailed from "@/components/LoadFailed.vue";
// Ma présence (OPT-02) : sur les sites où l'entité a activé la présence des employés, je pointe mon arrivée et mon
// départ (ils complètent la liste d'urgence). V2-1 (décisions Q1 et M4) : seulement si l'ENTITÉ l'a activée ; plus de
// QR personnel, aucun kiosque ne le lit. Rien ne s'affiche si aucun site ne l'a activée.
interface SiteState {
  public_id: string;
  name: string;
  present: boolean;
}
interface Presence {
  sites: SiteState[];
}
const { t } = useI18n();
const data = ref<Presence | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer » ; avant, le panneau disparaissait
// sans rien dire.
const loadError = ref<unknown>(null);
const busy = ref(false);
async function load() {
  try {
    data.value = await api<Presence>("/app/employee_presence");
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
// Retour à côté du bouton.
const fb = useActionFeedback();
async function run(key: string, success: string, action: () => Promise<void>) {
  busy.value = true;
  try {
    if (await fb.attempt(key, action, success)) await load();
  } finally {
    busy.value = false;
  }
}
function toggle(site: SiteState) {
  const key = `site:${site.public_id}`;
  const done = t(site.present ? "app.feedback.left_site" : "app.feedback.arrived_site", { site: site.name });
  return run(key, done, async () => {
    await api(`/app/employee_presence/${site.present ? "leave" : "arrive"}`, {
      method: "POST",
      body: JSON.stringify({ site: site.public_id }),
    });
  });
}
onMounted(load);
</script>
<template>
  <section v-if="data && data.sites.length" class="panel" data-testid="employee-presence">
    <h2>{{ t("app.employee_presence.title") }}</h2>
    <p class="muted">{{ t("app.employee_presence.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <ul class="list">
      <li v-for="site in data.sites" :key="site.public_id" :data-site="site.public_id">
        {{ site.name }} —
        {{ site.present ? t("app.employee_presence.present") : t("app.employee_presence.absent") }}
        <button type="button" class="button" :disabled="busy" @click="toggle(site)">
          {{ site.present ? t("app.employee_presence.leave") : t("app.employee_presence.arrive") }}
        </button>
        <ActionFeedback :feedback="fb" :at="`site:${site.public_id}`" />
      </li>
    </ul>
  </section>
  <section v-else-if="loadError" class="panel" data-testid="employee-presence">
    <h2>{{ t("app.employee_presence.title") }}</h2>
    <LoadFailed :error="loadError" @retry="load" />
  </section>
</template>
