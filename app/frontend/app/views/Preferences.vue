<script setup lang="ts">
import { onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import EmployeePresencePanel from "@/app/components/EmployeePresencePanel.vue";
import LoadFailed from "@/components/LoadFailed.vue";
// « Mes notifications » (NOT-05) : canal de l'avis d'arrivée de mes visiteurs, assistant qui reçoit mes avis et prépare
// mes visites, et hôtes qui m'ont choisi comme assistant. Le serveur vérifie que l'assistant a un compte dans l'entité.
interface Person {
  login: string;
  name: string;
  department?: string | null;
}
interface Preferences {
  email: boolean;
  teams: boolean;
  teams_available: boolean;
  teams_mode?: string;
  delegate: Person | null;
  delegators: Person[];
}
const { t } = useI18n();
const prefs = ref<Preferences | null>(null);
const query = ref("");
const results = ref<Person[]>([]);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », pour les préférences comme
// pour la recherche d'un collègue (avant : message en haut de page, sans relance).
const loadError = ref<unknown>(null);
const searchError = ref<unknown>(null);
// Retour dans le bloc modifié : canaux ou suppléance.
const fb = useActionFeedback();
async function save(changes: Record<string, unknown>, box?: HTMLInputElement) {
  const key = box ? "channels" : "delegate";
  fb.clear();
  try {
    prefs.value = (
      await api<{ preferences: Preferences }>("/app/preferences", {
        method: "PATCH",
        body: JSON.stringify({ preferences: changes }),
      })
    ).preferences;
    fb.ok(key, t("app.saved"));
    results.value = [];
    query.value = "";
  } catch (e) {
    fb.fail(key, e);
    // Refusé : la case reprend l'état enregistré (une case décochée refusée redevient cochée).
    if (box) box.checked = !box.checked;
  }
}
function toggle(channel: "email" | "teams", event: Event) {
  const box = event.target as HTMLInputElement;
  void save({ [channel]: box.checked }, box);
}
// Terme cherché sans résultat (null tant qu'aucune recherche n'a répondu) : l'écran le dit.
const searchedEmpty = ref<string | null>(null);
async function search() {
  searchedEmpty.value = null;
  searchError.value = null;
  if (query.value.trim().length < 3) {
    results.value = [];
    return;
  }
  try {
    const term = query.value;
    results.value = (
      await api<{ colleagues: Person[] }>(`/app/preferences/colleagues?q=${encodeURIComponent(term)}`)
    ).colleagues;
    if (!results.value.length && term === query.value) searchedEmpty.value = term.trim();
  } catch (e) {
    results.value = [];
    searchError.value = e;
  }
}
async function load() {
  try {
    prefs.value = (await api<{ preferences: Preferences }>("/app/preferences")).preferences;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="preferences">
    <h1>{{ t("app.preferences.title") }}</h1>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <template v-if="prefs">
      <fieldset>
        <legend>{{ t("app.preferences.channels") }}</legend>
        <label class="check">
          <input
            type="checkbox"
            :checked="prefs.email"
            :disabled="!prefs.teams_available"
            @change="toggle('email', $event)"
          />
          {{ t("app.preferences.email") }}
        </label>
        <label v-if="prefs.teams_available" class="check">
          <input type="checkbox" name="teams" :checked="prefs.teams" @change="toggle('teams', $event)" />
          {{ t("app.preferences.teams") }}
          <span v-if="prefs.teams_mode === 'simulated'" class="muted"
            >— {{ t("app.integrations.modes.simulated") }}</span
          >
        </label>
        <p v-if="!prefs.teams_available" class="muted">{{ t("app.preferences.teams_later") }}</p>
        <ActionFeedback :feedback="fb" at="channels" />
      </fieldset>
      <fieldset data-testid="delegate">
        <legend>{{ t("app.preferences.delegate") }}</legend>
        <p class="muted">{{ t("app.preferences.delegate_intro") }}</p>
        <p v-if="prefs.delegate" data-testid="delegate-current">
          {{ prefs.delegate.name }}
          <button type="button" class="link" @click="save({ delegate: '' })">
            {{ t("app.preferences.delegate_remove") }}
          </button>
        </p>
        <div class="field">
          <label for="delegate-query">{{ t("app.preferences.delegate_search") }}</label>
          <input id="delegate-query" v-model="query" autocomplete="off" @input="search" />
        </div>
        <LoadFailed v-if="searchError" :error="searchError" @retry="search" />
        <p v-if="searchedEmpty" class="muted" role="status" data-testid="delegate-none">
          {{ t("app.preferences.delegate_none", { query: searchedEmpty }) }}
        </p>
        <ul v-if="results.length" class="list">
          <li v-for="person in results" :key="person.login">
            <button type="button" class="link" @click="save({ delegate: person.login })">
              {{ person.name }}<span v-if="person.department" class="muted"> — {{ person.department }}</span>
            </button>
          </li>
        </ul>
        <ActionFeedback :feedback="fb" at="delegate" />
      </fieldset>
      <section v-if="prefs.delegators.length" data-testid="delegators">
        <h3>{{ t("app.preferences.delegators") }}</h3>
        <ul>
          <li v-for="person in prefs.delegators" :key="person.login">{{ person.name }}</li>
        </ul>
      </section>
    </template>
  </section>
  <EmployeePresencePanel />
</template>
