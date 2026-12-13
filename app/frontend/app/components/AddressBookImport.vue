<script setup lang="ts">
import FileInput from "@/components/FileInput.vue";
import { computed, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
// Import d'un carnet d'adresses exporté d'une autre solution (guide de migration SaaS, Q-L3-17) : choix du carnet
// (partagé pour qui pré-enregistre pour tout hôte, sinon son carnet personnel), aperçu des comptes sans rien
// enregistrer, puis application du même fichier. Le serveur revérifie droits et fichier.
const emit = defineEmits<{ (e: "imported"): void }>();
const { t } = useI18n();
const session = useSessionStore();
interface ImportResult {
  created: number;
  duplicates: number;
  rejected: number;
  applied: boolean;
  errors: { line: number; fields: Record<string, string> }[];
}
const canShare = computed(() => session.can("visits.create_any"));
const book = ref<"shared" | "own">(canShare.value ? "shared" : "own");
const file = ref<File | null>(null);
const result = ref<ImportResult | null>(null);
const error = ref<string | null>(null);
const busy = ref(false);
async function send(apply: boolean) {
  if (!file.value) return;
  busy.value = true;
  error.value = null;
  const body = new FormData();
  body.append("file", file.value);
  body.append("book", book.value);
  if (apply) body.append("apply", "1");
  try {
    result.value = await api<ImportResult>("/app/visitors/import", { method: "POST", body });
    if (apply) {
      file.value = null;
      emit("imported");
    }
  } catch (e) {
    result.value = null;
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  } finally {
    busy.value = false;
  }
}
function choose(event: Event) {
  file.value = (event.target as HTMLInputElement).files?.[0] ?? null;
  result.value = null;
  void send(false);
}
</script>
<template>
  <section class="panel" data-testid="book-import" aria-labelledby="book-import-title">
    <h3 id="book-import-title">{{ t("app.visitors.import.title") }}</h3>
    <p class="muted">{{ t("app.visitors.import.intro") }}</p>
    <div class="form form--inline">
      <div class="field">
        <label for="book-import-book">{{ t("app.visitors.book") }}</label>
        <select id="book-import-book" v-model="book" :disabled="busy" @change="file && send(false)">
          <option v-if="canShare" value="shared">{{ t("app.visitors.import.shared") }}</option>
          <option value="own">{{ t("app.visitors.import.own") }}</option>
        </select>
      </div>
      <div class="field">
        <label for="book-import-file">{{ t("app.visitors.import.file") }}</label>
        <FileInput id="book-import-file" accept=".csv,.xlsx,text/csv" :disabled="busy" @change="choose" />
      </div>
      <a class="button button--ghost button--small" href="/app/visitors/import_template">{{
        t("app.visits.import.template")
      }}</a>
    </div>
    <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    <div v-if="result" role="status" data-testid="book-import-result">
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
        {{ t("app.visitors.import.apply", { count: result.created }) }}
      </button>
    </div>
  </section>
</template>
