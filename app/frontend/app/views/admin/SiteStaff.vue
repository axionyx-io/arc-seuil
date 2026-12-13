<script setup lang="ts">
import { nextTick, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import FileInput from "@/components/FileInput.vue";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import LoadFailed from "@/components/LoadFailed.vue";
// Employés déclarés par site (V2-1, Axionyx 02/12 ; décisions Q1 et E1 d'Axionyx) : la liste d'urgence et l'appel nominal
// les comptent toujours, sans pointage. Déclarer, modifier le service, désactiver, retirer ; ou importer une liste
// (CSV ou Excel : Prénom, Nom, Service) avec un aperçu avant d'enregistrer. Le serveur revérifie droits et fichier.
interface Staff {
  public_id: string;
  name: string;
  department: string | null;
  active: boolean;
}
interface ImportResult {
  created: number;
  duplicates: number;
  rejected: number;
  applied: boolean;
  errors: { line: number; fields: Record<string, string> }[];
}
const { t } = useI18n();
const sites = ref<{ public_id: string; name: string }[]>([]);
const site = ref<string | null>(null);
const staff = ref<Staff[]>([]);
const draft = reactive({ name: "", department: "" });
const loadError = ref<unknown>(null);
const fb = useActionFeedback();
async function load() {
  try {
    const query = site.value ? `?site=${encodeURIComponent(site.value)}` : "";
    const result = await api<{ sites: typeof sites.value; site: string | null; staff: Staff[] }>(
      `/app/admin/site_staff${query}`,
    );
    sites.value = result.sites;
    site.value = result.site;
    staff.value = result.staff;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
async function run(key: string, success: string, action: () => Promise<void>) {
  fb.clear();
  if (await fb.attempt(key, action, success)) await load();
}
function create() {
  return run("create", t("app.site_staff.created", { name: draft.name }), async () => {
    await api("/app/admin/site_staff", {
      method: "POST",
      body: JSON.stringify({ site_staff: { site: site.value, ...draft } }),
    });
    draft.name = "";
    draft.department = "";
  });
}
function toggle(person: Staff) {
  return run(`row:${person.public_id}`, t("app.saved"), async () => {
    await api(`/app/admin/site_staff/${person.public_id}`, {
      method: "PATCH",
      body: JSON.stringify({ site_staff: { active: !person.active } }),
    });
  });
}
// Modification en ligne du nom et du service : même droit que « Déclarer » (le
// serveur revérifie), journalisée (site_staff.updated) ; Échap annule sans rien envoyer ; le focus revient sur « Modifier ».
const editing = ref<string | null>(null);
const edit = reactive({ name: "", department: "" });
async function focusSoon(selector: string) {
  await nextTick();
  document.querySelector<HTMLElement>(selector)?.focus();
}
function startEdit(person: Staff) {
  fb.clear();
  editing.value = person.public_id;
  edit.name = person.name;
  edit.department = person.department ?? "";
  void focusSoon(`#site-staff-edit-name-${person.public_id}`);
}
function cancelEdit(person: Staff) {
  editing.value = null;
  void focusSoon(`[data-edit="${person.public_id}"]`);
}
async function saveEdit(person: Staff) {
  await run(`row:${person.public_id}`, t("app.saved"), async () => {
    await api(`/app/admin/site_staff/${person.public_id}`, {
      method: "PATCH",
      body: JSON.stringify({ site_staff: { name: edit.name, department: edit.department } }),
    });
    editing.value = null;
  });
  if (editing.value === null) void focusSoon(`[data-edit="${person.public_id}"]`);
}
function remove(person: Staff) {
  if (!window.confirm(t("app.site_staff.confirm_remove", { name: person.name }))) return;
  return run("list", t("app.site_staff.removed", { name: person.name }), async () => {
    await api(`/app/admin/site_staff/${person.public_id}`, { method: "DELETE" });
  });
}
// Import : aperçu dès le choix du fichier, puis application du même fichier.
const file = ref<File | null>(null);
const result = ref<ImportResult | null>(null);
const importError = ref<string | null>(null);
const busy = ref(false);
async function send(apply: boolean) {
  if (!file.value || !site.value) return;
  busy.value = true;
  importError.value = null;
  const body = new FormData();
  body.append("file", file.value);
  body.append("site", site.value);
  if (apply) body.append("apply", "1");
  try {
    result.value = await api<ImportResult>("/app/admin/site_staff/import", { method: "POST", body });
    if (apply) {
      file.value = null;
      await load();
    }
  } catch (e) {
    result.value = null;
    importError.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  } finally {
    busy.value = false;
  }
}
function choose(event: Event) {
  file.value = (event.target as HTMLInputElement).files?.[0] ?? null;
  result.value = null;
  void send(false);
}
function changeSite() {
  result.value = null;
  void load();
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="site-staff">
    <h1>{{ t("app.site_staff.title") }}</h1>
    <p class="muted">{{ t("app.site_staff.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <div v-if="sites.length > 1" class="field">
      <label for="site-staff-site">{{ t("app.site_staff.site") }}</label>
      <select id="site-staff-site" v-model="site" @change="changeSite">
        <option v-for="s in sites" :key="s.public_id" :value="s.public_id">{{ s.name }}</option>
      </select>
    </div>
    <p v-else-if="!sites.length && !loadError" class="muted">{{ t("app.site_staff.no_site") }}</p>
    <ActionFeedback :feedback="fb" at="list" />
    <table v-if="staff.length" class="table">
      <thead>
        <tr>
          <th>{{ t("app.site_staff.name") }}</th>
          <th>{{ t("app.site_staff.department") }}</th>
          <th>{{ t("app.site_staff.state") }}</th>
          <th>
            <span class="visually-hidden">{{ t("app.desk.actions") }}</span>
          </th>
        </tr>
      </thead>
      <tbody data-testid="site-staff-rows">
        <tr v-for="person in staff" :key="person.public_id" :data-staff="person.public_id">
          <template v-if="editing === person.public_id">
            <td>
              <input
                :id="`site-staff-edit-name-${person.public_id}`"
                v-model="edit.name"
                :form="`site-staff-edit-${person.public_id}`"
                :aria-label="t('app.site_staff.name_of', { name: person.name })"
                required
                maxlength="120"
                autocomplete="off"
                @keydown.esc.prevent="cancelEdit(person)"
              />
            </td>
            <td>
              <input
                v-model="edit.department"
                :form="`site-staff-edit-${person.public_id}`"
                :aria-label="t('app.site_staff.department_of', { name: person.name })"
                maxlength="120"
                autocomplete="off"
                @keydown.esc.prevent="cancelEdit(person)"
              />
            </td>
          </template>
          <template v-else>
            <td>{{ person.name }}</td>
            <td>{{ person.department }}</td>
          </template>
          <td>{{ person.active ? t("app.site_staff.active") : t("app.site_staff.inactive") }}</td>
          <td v-if="editing === person.public_id">
            <form
              :id="`site-staff-edit-${person.public_id}`"
              class="cell-actions"
              @submit.prevent="saveEdit(person)"
              @keydown.esc.prevent="cancelEdit(person)"
            >
              <button type="submit" class="button button--small">{{ t("app.save") }}</button>
              <button type="button" class="link" @click="cancelEdit(person)">
                {{ t("app.site_staff.cancel_edit") }}
              </button>
            </form>
            <ActionFeedback :feedback="fb" :at="`row:${person.public_id}`" />
          </td>
          <td v-else>
            <button type="button" class="link" :data-edit="person.public_id" @click="startEdit(person)">
              {{ t("app.site_staff.edit") }}
            </button>
            <button type="button" class="link" @click="toggle(person)">
              {{ person.active ? t("app.site_staff.deactivate") : t("app.site_staff.activate") }}
            </button>
            <button type="button" class="link" @click="remove(person)">{{ t("app.remove") }}</button>
            <ActionFeedback :feedback="fb" :at="`row:${person.public_id}`" />
          </td>
        </tr>
      </tbody>
    </table>
    <p v-else-if="site" class="muted" data-testid="site-staff-empty">{{ t("app.site_staff.empty") }}</p>
    <form v-if="site" class="form form--inline" data-testid="site-staff-new" @submit.prevent="create">
      <div class="field">
        <label for="site-staff-name">{{ t("app.site_staff.name") }}</label>
        <input id="site-staff-name" v-model="draft.name" required maxlength="120" autocomplete="off" />
      </div>
      <div class="field">
        <label for="site-staff-department">{{ t("app.site_staff.department") }}</label>
        <input id="site-staff-department" v-model="draft.department" maxlength="120" autocomplete="off" />
      </div>
      <button type="submit" class="button">{{ t("app.site_staff.declare") }}</button>
      <ActionFeedback :feedback="fb" at="create" />
    </form>
    <section
      v-if="site"
      class="panel"
      data-testid="site-staff-import"
      aria-labelledby="site-staff-import-title"
    >
      <h2 id="site-staff-import-title">{{ t("app.site_staff.import.title") }}</h2>
      <p class="muted">{{ t("app.site_staff.import.intro") }}</p>
      <div class="form form--inline">
        <div class="field">
          <label for="site-staff-file">{{ t("app.visitors.import.file") }}</label>
          <FileInput id="site-staff-file" accept=".csv,.xlsx,text/csv" :disabled="busy" @change="choose" />
        </div>
        <a class="button button--ghost button--small" href="/app/admin/site_staff/import_template">{{
          t("app.visits.import.template")
        }}</a>
      </div>
      <p v-if="importError" role="alert" class="flash flash--alert">{{ importError }}</p>
      <div v-if="result" role="status" data-testid="site-staff-import-result">
        <p>
          {{
            t(result.applied ? "app.visitors.import.done" : "app.visitors.import.preview", {
              created: result.created,
              duplicates: result.duplicates,
              rejected: result.rejected,
            })
          }}
        </p>
        <ul v-if="result.errors.length" class="flash flash--alert">
          <li v-for="issue in result.errors" :key="issue.line">
            {{ t("app.visits.import.line", { line: issue.line }) }} :
            {{ Object.values(issue.fields).join(", ") }}
          </li>
        </ul>
        <button
          v-if="!result.applied && result.created > 0"
          type="button"
          class="button"
          :disabled="busy"
          @click="send(true)"
        >
          {{ t("app.site_staff.import.apply", { count: result.created }) }}
        </button>
      </div>
    </section>
  </section>
</template>
