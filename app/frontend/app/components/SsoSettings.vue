<script setup lang="ts">
import { formatInAppZone } from "@/lib/datetime";
import { onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError, errorMessage } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import type { SsoState } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Connexion unique OIDC de l'entité (INT-09), dans l'écran des rôles : réglage du fournisseur (secret en écriture seule,
// jamais relu), domaines à prouver par un enregistrement DNS, état des métadonnées et du coupe-circuit. Modifier le
// réglage exige toutes les permissions (le serveur reste juge) ; les groupes du jeton se relient aux rôles plus haut,
// sous la forme « oidc:<identifiant du groupe> ».
const { t, locale } = useI18n();
const state = ref<SsoState | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const draft = reactive({
  protocol: "oidc",
  enabled: false,
  issuer: "",
  client_id: "",
  client_secret: "",
  groups_claim: "groups",
  saml_idp_entity_id: "",
  saml_idp_sso_url: "",
  saml_idp_certificate: "",
  saml_groups_attribute: "",
  saml_login_attribute: "",
});
const domain = ref("");
function when(iso: string | null) {
  return iso
    ? formatInAppZone(iso, locale.value, { dateStyle: "medium", timeStyle: "short" })
    : t("app.sso.never");
}
function fill(next: SsoState) {
  state.value = next;
  const p = next.provider;
  draft.protocol = p?.protocol ?? "oidc";
  draft.enabled = p?.enabled ?? false;
  draft.saml_idp_entity_id = p?.saml_idp_entity_id ?? "";
  draft.saml_idp_sso_url = p?.saml_idp_sso_url ?? "";
  draft.saml_idp_certificate = "";
  draft.saml_groups_attribute = p?.saml_groups_attribute ?? "";
  draft.saml_login_attribute = p?.saml_login_attribute ?? "";
  draft.issuer = p?.issuer ?? "";
  draft.client_id = p?.client_id ?? "";
  draft.client_secret = "";
  draft.groups_claim = p?.groups_claim ?? "groups";
}
async function load() {
  try {
    fill(await api<SsoState>("/app/admin/sso_provider"));
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
// Retour à côté du bouton (le message tombait en haut du panneau, loin du formulaire).
const fb = useActionFeedback();
async function act(key: string, call: () => Promise<unknown>, done: string) {
  fb.clear();
  try {
    await call();
    fb.ok(key, t(done));
    await load();
  } catch (e) {
    const reason = e instanceof ApiError ? (e.payload as { reason?: string } | null)?.reason : undefined;
    fb.failWith(
      key,
      reason ? t(`app.sso.refused.${reason}`) : errorMessage(e, t("common.error"), t("app.forbidden")),
    );
  }
}
function save() {
  // Champs vides en écriture seule (secret, certificat) : inchangés côté serveur.
  const body = { ...draft } as Record<string, unknown>;
  if (!draft.saml_idp_certificate) delete body.saml_idp_certificate;
  void act(
    "provider",
    () => api("/app/admin/sso_provider", { method: "PATCH", body: JSON.stringify({ sso_provider: body }) }),
    "app.sso.saved",
  );
}
function refresh() {
  void act("provider", () => api("/app/admin/sso_provider/refresh", { method: "POST" }), "app.sso.refreshed");
}
function addDomain() {
  void act(
    "domain-form",
    () =>
      api("/app/admin/sso_provider/domains", {
        method: "POST",
        body: JSON.stringify({ domain: domain.value }),
      }),
    "app.sso.domain_added",
  ).then(() => (domain.value = ""));
}
function verify(id: string) {
  void act(
    `domain:${id}`,
    () => api(`/app/admin/sso_provider/domains/${id}/verify`, { method: "POST" }),
    "app.sso.verified",
  );
}
function removeDomain(id: string) {
  void act(
    "domains",
    () => api(`/app/admin/sso_provider/domains/${id}`, { method: "DELETE" }),
    "app.sso.domain_removed",
  );
}
function removeProvider() {
  if (window.confirm(t("app.sso.confirm_remove")))
    void act("removed", () => api("/app/admin/sso_provider", { method: "DELETE" }), "app.sso.removed");
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="sso-settings" aria-labelledby="sso-settings-title">
    <h3 id="sso-settings-title">{{ t("app.sso.title") }}</h3>
    <p class="muted">{{ t("app.sso.intro") }}</p>
    <ActionFeedback :feedback="fb" at="removed" />
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <template v-if="state">
      <p v-if="draft.protocol === 'oidc'">
        {{ t("app.sso.redirect_uri") }} <code data-testid="sso-redirect-uri">{{ state.redirect_uri }}</code>
      </p>
      <dl v-else class="facts" data-testid="sso-saml-sp">
        <dt>{{ t("app.sso.saml_acs") }}</dt>
        <dd>
          <code>{{ state.saml_acs_url }}</code>
        </dd>
        <dt>{{ t("app.sso.saml_sp_entity") }}</dt>
        <dd>
          <code>{{ state.provider?.saml_sp_entity_id ?? t("app.sso.saml_sp_entity_after_save") }}</code>
        </dd>
      </dl>
      <p
        v-if="!state.app_url_configured"
        role="alert"
        class="flash flash--alert"
        data-testid="sso-no-app-url"
      >
        {{ t("app.sso.no_app_url") }}
      </p>
      <p v-if="!state.can_manage" class="muted" data-testid="sso-read-only">{{ t("app.sso.read_only") }}</p>
      <dl v-if="state.provider" class="facts" data-testid="sso-status">
        <dt>{{ t("app.sso.status") }}</dt>
        <dd :data-enabled="state.provider.enabled">
          {{ state.provider.enabled ? t("app.sso.enabled") : t("app.sso.disabled") }}
          <span v-if="state.provider.circuit_open" class="tag">{{ t("app.sso.circuit_open") }}</span>
        </dd>
        <template v-if="state.provider.protocol === 'oidc'">
          <dt>{{ t("app.sso.metadata") }}</dt>
          <dd>
            {{ when(state.provider.metadata_fetched_at) }}
            <span v-if="state.provider.metadata_failed_at" class="tag">
              {{ t("app.sso.metadata_failed", { at: when(state.provider.metadata_failed_at) }) }}
            </span>
          </dd>
        </template>
      </dl>
      <form v-if="state.can_manage" class="panel" data-testid="sso-form" @submit.prevent="save">
        <label class="check">
          <input v-model="draft.enabled" type="checkbox" name="enabled" />
          {{ t("app.sso.enable") }}
        </label>
        <fieldset>
          <legend>{{ t("app.sso.protocol") }}</legend>
          <label v-for="p in state.protocols" :key="p" class="check">
            <input v-model="draft.protocol" type="radio" name="protocol" :value="p" />
            {{ t(`app.sso.protocols.${p}`) }}
          </label>
        </fieldset>
        <template v-if="draft.protocol === 'saml'">
          <label>
            {{ t("app.sso.saml_idp_entity_id") }}
            <input v-model="draft.saml_idp_entity_id" name="saml_idp_entity_id" required autocomplete="off" />
          </label>
          <label>
            {{ t("app.sso.saml_idp_sso_url") }}
            <input v-model="draft.saml_idp_sso_url" name="saml_idp_sso_url" type="url" required />
          </label>
          <label>
            {{ t("app.sso.saml_certificate") }}
            <textarea
              v-model="draft.saml_idp_certificate"
              name="saml_idp_certificate"
              rows="6"
              :required="!state.provider?.saml_certificate"
              :placeholder="
                state.provider?.saml_certificate ? t('app.sso.secret_kept') : '-----BEGIN CERTIFICATE-----'
              "
            ></textarea>
          </label>
          <p v-if="state.provider?.saml_certificate" class="muted" data-testid="sso-saml-certificate">
            {{
              t("app.sso.saml_certificate_info", {
                sha: state.provider.saml_certificate.sha256.slice(0, 23),
                at: when(state.provider.saml_certificate.not_after),
              })
            }}
          </p>
          <label>
            {{ t("app.sso.saml_login_attribute") }}
            <input
              v-model="draft.saml_login_attribute"
              name="saml_login_attribute"
              :placeholder="state.saml_defaults.login_attribute"
            />
          </label>
          <label>
            {{ t("app.sso.saml_groups_attribute") }}
            <input
              v-model="draft.saml_groups_attribute"
              name="saml_groups_attribute"
              :placeholder="state.saml_defaults.groups_attribute"
            />
          </label>
        </template>
        <template v-else>
          <label>
            {{ t("app.sso.issuer") }}
            <input
              v-model="draft.issuer"
              name="issuer"
              type="url"
              required
              placeholder="https://login.microsoftonline.com/…/v2.0"
            />
          </label>
          <label>
            {{ t("app.sso.client_id") }}
            <input v-model="draft.client_id" name="client_id" required autocomplete="off" />
          </label>
          <label>
            {{ t("app.sso.client_secret") }}
            <input
              v-model="draft.client_secret"
              name="client_secret"
              type="password"
              autocomplete="new-password"
              :placeholder="state.provider?.secret_set ? t('app.sso.secret_kept') : ''"
            />
          </label>
          <label>
            {{ t("app.sso.groups_claim") }}
            <select v-model="draft.groups_claim" name="groups_claim">
              <option v-for="claim in state.groups_claims" :key="claim" :value="claim">{{ claim }}</option>
            </select>
          </label>
        </template>
        <div class="actions">
          <button type="submit" class="button">{{ t("app.save") }}</button>
          <button
            v-if="state.provider?.protocol === 'oidc'"
            type="button"
            class="button button--ghost"
            @click="refresh"
          >
            {{ t("app.sso.refresh") }}
          </button>
          <button v-if="state.provider" type="button" class="link" @click="removeProvider">
            {{ t("app.sso.remove") }}
          </button>
          <ActionFeedback :feedback="fb" at="provider" />
        </div>
      </form>
      <template v-if="state.provider">
        <h4>{{ t("app.sso.domains") }}</h4>
        <p class="muted">{{ t("app.sso.domains_intro") }}</p>
        <ActionFeedback :feedback="fb" at="domains" />
        <ul class="plain" data-testid="sso-domains">
          <li v-for="d in state.provider.domains" :key="d.id" :data-domain="d.domain">
            <strong>{{ d.domain }}</strong>
            <span v-if="d.verified_at" class="tag">{{
              t("app.sso.domain_verified", { at: when(d.verified_at) })
            }}</span>
            <template v-else>
              <span class="tag">{{ t("app.sso.domain_pending") }}</span>
              <span class="muted">
                {{ t("app.sso.txt_record") }} <code>{{ d.txt_name }}</code> = <code>{{ d.txt_value }}</code>
              </span>
              <button v-if="state.can_manage" type="button" class="link" @click="verify(d.id)">
                {{ t("app.sso.verify") }}
              </button>
            </template>
            <button
              v-if="state.can_manage"
              type="button"
              class="link"
              :aria-label="t('app.sso.remove_domain', { domain: d.domain })"
              @click="removeDomain(d.id)"
            >
              ×
            </button>
            <ActionFeedback :feedback="fb" :at="`domain:${d.id}`" />
          </li>
        </ul>
        <form
          v-if="state.can_manage"
          class="filters"
          data-testid="sso-domain-form"
          @submit.prevent="addDomain"
        >
          <label>
            {{ t("app.sso.domain") }}
            <input v-model="domain" name="domain" required placeholder="acme.example" autocomplete="off" />
          </label>
          <button type="submit" class="button button--small">{{ t("app.sso.add_domain") }}</button>
          <ActionFeedback :feedback="fb" at="domain-form" />
        </form>
      </template>
    </template>
  </section>
</template>
