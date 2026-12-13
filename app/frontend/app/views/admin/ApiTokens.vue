<script setup lang="ts">
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import { onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { formatInAppZone } from "@/lib/datetime";
import { api } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import FocusPanel from "@/app/components/FocusPanel.vue";
import Icon from "@/components/Icon.vue";
import type { ApiTokenRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Jetons de l'API publique de l'entité (INT-08, docs/api.md) : émission (le jeton n'est montré qu'une fois, le serveur
// n'en garde que l'empreinte), état, dernière utilisation, révocation. Désignés par leur identifiant public (règle 3).
// Les tâches serveur seuil:api_tokens:* restent le recours sans interface.
const { t, locale } = useI18n();
const tokens = ref<ApiTokenRow[]>([]);
// Retour à côté du bouton (« Révoquer » ne disait rien, l'échec tombait en haut de page).
const fb = useActionFeedback();
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const issued = ref<{ name: string; token: string } | null>(null);
const copied = ref(false);
const draft = reactive({ name: "", expires_on: "" });
const busy = ref(false);

async function load() {
  try {
    tokens.value = (await api<{ api_tokens: ApiTokenRow[] }>("/app/api_tokens")).api_tokens;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
async function create() {
  busy.value = true;
  const body: Record<string, unknown> = { name: draft.name.trim(), scopes: ["read"] };
  if (draft.expires_on) body.expires_at = `${draft.expires_on}T23:59:59`;
  const result = await fb.run(
    "create",
    () =>
      api<{ api_token: ApiTokenRow; token: string }>("/app/api_tokens", {
        method: "POST",
        body: JSON.stringify(body),
      }),
    (done) => t("app.feedback.token_created", { name: done.api_token.name }),
  );
  busy.value = false;
  if (!result) return;
  issued.value = { name: result.api_token.name, token: result.token };
  copied.value = false;
  draft.name = "";
  draft.expires_on = "";
  await load();
}
async function copy() {
  if (!issued.value) return;
  try {
    await navigator.clipboard.writeText(issued.value.token);
    copied.value = true;
  } catch {
    copied.value = false; // presse-papiers refusé : le jeton reste sélectionnable dans le champ
  }
}
async function revoke(token: ApiTokenRow) {
  if (!window.confirm(t("app.api_tokens.confirm_revoke", { name: token.name }))) return;
  await fb.run(
    `row:${token.public_id}`,
    () => api(`/app/api_tokens/${token.public_id}`, { method: "DELETE" }),
    t("app.feedback.token_revoked", { name: token.name }),
  );
  await load();
}
// État : couleur ET icône ET libellé (ADR-0027, WCAG 1.4.1).
const STATES = {
  active: ["badge-ok", "check"],
  expired: ["badge-maybe", "clock"],
  revoked: ["badge-alert", "x"],
} as const;
function state(token: ApiTokenRow): keyof typeof STATES {
  if (token.revoked_at) return "revoked";
  if (token.expires_at && new Date(token.expires_at) <= new Date()) return "expired";
  return "active";
}
function day(value: string | null): string {
  return value
    ? formatInAppZone(value, locale.value, {
        year: "numeric",
        month: "short",
        day: "numeric",
        hour: "2-digit",
        minute: "2-digit",
      })
    : t("app.api_tokens.never");
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="api-tokens">
    <h1>{{ t("app.api_tokens.title") }}</h1>
    <p class="muted">{{ t("app.api_tokens.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <FocusPanel
      v-if="issued"
      :title="t('app.api_tokens.issued_title', { name: issued.name })"
      testid="api-token-issued"
      @cancel="issued = null"
    >
      <p class="flash flash--warning">{{ t("app.api_tokens.once") }}</p>
      <div class="field">
        <label for="api-token-value">{{ t("app.api_tokens.token") }}</label>
        <input
          id="api-token-value"
          :value="issued.token"
          readonly
          data-testid="api-token-value"
          @focus="($event.target as HTMLInputElement).select()"
        />
      </div>
      <div class="actions">
        <button type="button" class="button" @click="copy">{{ t("app.api_tokens.copy") }}</button>
        <span v-if="copied" role="status" class="muted">{{ t("app.api_tokens.copied") }}</span>
        <button type="button" class="link" @click="issued = null">{{ t("app.api_tokens.done") }}</button>
      </div>
    </FocusPanel>
    <form class="form form--inline" data-testid="api-token-form" @submit.prevent="create">
      <div class="field">
        <label for="api-token-name">{{ t("app.api_tokens.name") }}</label>
        <input id="api-token-name" v-model="draft.name" required maxlength="120" autocomplete="off" />
      </div>
      <div class="field">
        <label for="api-token-expiry">{{ t("app.api_tokens.expires_on") }}</label>
        <input id="api-token-expiry" v-model="draft.expires_on" type="date" />
      </div>
      <button type="submit" class="button" :disabled="busy || !draft.name.trim()">
        {{ t("app.api_tokens.create") }}
      </button>
      <ActionFeedback :feedback="fb" at="create" />
    </form>
    <p v-if="tokens.length === 0 && !loadError" class="muted">{{ t("app.api_tokens.none") }}</p>
    <ScrollRegion v-else-if="tokens.length" :label="t('app.api_tokens.title')">
      <table class="table" data-testid="api-token-rows">
        <thead>
          <tr>
            <th>{{ t("app.api_tokens.name") }}</th>
            <th>{{ t("app.api_tokens.state") }}</th>
            <th>{{ t("app.api_tokens.expires_on") }}</th>
            <th>{{ t("app.api_tokens.last_used") }}</th>
            <th>
              <span class="visually-hidden">{{ t("app.api_tokens.actions") }}</span>
            </th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="token in tokens" :key="token.public_id" :data-token="token.public_id">
            <td>{{ token.name }}</td>
            <td>
              <span class="badge" :class="STATES[state(token)][0]" :data-state="state(token)">
                <Icon :name="STATES[state(token)][1]" :size="16" />{{
                  t(`app.api_tokens.states.${state(token)}`)
                }}
              </span>
            </td>
            <td>{{ token.expires_at ? day(token.expires_at) : t("app.api_tokens.no_expiry") }}</td>
            <td>{{ day(token.last_used_at) }}</td>
            <td>
              <button
                v-if="!token.revoked_at"
                type="button"
                class="button button--small button--danger"
                @click="revoke(token)"
              >
                {{ t("app.api_tokens.revoke") }}
              </button>
              <ActionFeedback :feedback="fb" :at="`row:${token.public_id}`" />
            </td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
  </section>
</template>
