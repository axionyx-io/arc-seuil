<script setup lang="ts">
import { onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import type { SiteRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Copie des réglages de l'entité de ce site vers un autre de ses sites (ADM-15) : groupes choisis, aperçu des
// changements, puis copie (journalisée côté serveur). Site par défaut, partage du registre, Wi-Fi et bâtiment ne
// sont jamais copiés.
const props = defineProps<{ siteId: string }>();
const { t } = useI18n();
const GROUPS = [
  "texts",
  "colors",
  "theme",
  "hosts",
  "policies",
  "kiosk",
  "badges",
  "labels",
  "wifi",
  "notifications",
  "departure",
] as const;
// Clé réglée → groupe affiché (mêmes groupes que SiteSettingsCopy::GROUPS côté serveur).
const KEY_GROUP: Record<string, string> = {
  texts: "texts",
  texts_doc: "texts", // mise en forme des textes (V2 point 15), jamais montrée à part
  colors: "colors",
  logo: "theme",
  logo_alt: "theme",
  background: "theme",
  hosts_mode: "hosts",
  host_logins: "hosts",
  policy_kinds: "policies",
  expected_only: "kiosk",
  employee_presence: "kiosk",
  access_control: "badges",
  badge_margin_min: "badges",
  default_access_profile: "badges",
  label_width_mm: "labels",
  label_height_mm: "labels",
  wifi_enabled: "wifi",
  reminder_enabled: "notifications",
  reminder_at: "notifications",
  overstay_alert: "notifications",
  overstay_margin_min: "notifications",
  auto_checkout_at: "departure",
  parcel_reminder_hours: "notifications",
  reception_email: "notifications",
};
const sites = ref<SiteRow[]>([]);
const target = ref("");
const groups = reactive<Record<string, boolean>>(Object.fromEntries(GROUPS.map((g) => [g, false])));
const changes = ref<string[] | null>(null);
const applied = ref(false);
const error = ref<string | null>(null);
async function send(apply: boolean) {
  error.value = null;
  applied.value = false;
  try {
    const result = await api<{ changes: Record<string, unknown>; applied: boolean }>(
      `/app/admin/sites/${props.siteId}/copy_settings`,
      {
        method: "POST",
        body: JSON.stringify({ target: target.value, groups: GROUPS.filter((g) => groups[g]), apply }),
      },
    );
    changes.value = [...new Set(Object.keys(result.changes).map((key) => KEY_GROUP[key] ?? key))];
    applied.value = result.applied;
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"), t("common.not_found"));
  }
}
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer » ; avant, le bloc « Copier vers un
// autre site » disparaissait sans rien dire (erreur non rattrapée).
const loadError = ref<unknown>(null);
async function load() {
  try {
    sites.value = (await api<{ sites: SiteRow[] }>("/app/admin/sites")).sites.filter(
      (s) => s.public_id !== props.siteId,
    );
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
  target.value = sites.value[0]?.public_id ?? "";
}
onMounted(load);
</script>
<template>
  <div v-if="loadError" class="form" data-testid="site-copy">
    <p>
      <strong>{{ t("app.admin.copy.title") }}</strong>
    </p>
    <LoadFailed :error="loadError" @retry="load" />
  </div>
  <form v-else-if="sites.length" class="form" data-testid="site-copy" @submit.prevent="send(false)">
    <fieldset>
      <legend>{{ t("app.admin.copy.title") }}</legend>
      <p class="muted">{{ t("app.admin.copy.intro") }}</p>
      <div class="field">
        <label for="copy-target">{{ t("app.admin.copy.target") }}</label>
        <select id="copy-target" v-model="target" @change="changes = null">
          <option v-for="s in sites" :key="s.public_id" :value="s.public_id">{{ s.name }}</option>
        </select>
      </div>
      <label v-for="g in GROUPS" :key="g" class="check">
        <input v-model="groups[g]" type="checkbox" @change="changes = null" />
        {{ t(`app.admin.copy.groups.${g}`) }}
      </label>
      <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
      <div v-if="changes" role="status" data-testid="copy-changes">
        <p v-if="applied" class="flash flash--notice">
          {{ t("app.admin.copy.done", { count: changes.length }) }}
        </p>
        <p v-else-if="changes.length === 0" class="muted">{{ t("app.admin.copy.nothing") }}</p>
        <template v-else>
          <p>{{ t("app.admin.copy.preview") }}</p>
          <ul>
            <li v-for="group in changes" :key="group">{{ t(`app.admin.copy.groups.${group}`) }}</li>
          </ul>
        </template>
      </div>
      <button type="submit" class="button button--small">{{ t("app.admin.copy.show") }}</button>
      <button
        v-if="changes && changes.length && !applied"
        type="button"
        class="button button--small"
        @click="send(true)"
      >
        {{ t("app.admin.copy.apply") }}
      </button>
    </fieldset>
  </form>
</template>
