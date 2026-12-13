<script setup lang="ts">
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import { computed, onMounted, reactive, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError, errorMessage } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import type { RolesState } from "@/app/types";
import SsoSettings from "@/app/components/SsoSettings.vue";
import LoadFailed from "@/components/LoadFailed.vue";
import { groupName } from "@/lib/ldapDn";
import AdvancedKey from "@/app/components/AdvancedKey.vue";
import { INTERNAL_KEY_PATTERN, internalKeyFrom } from "@/lib/internalKey";
// Rôles de l'entité (ADM-09) : rôles intégrés en lecture seule, rôles personnalisés (permissions que l'on détient
// soi-même), attributions individuelles et par groupe AD. Les refus du serveur (élévation, soi-même, dernier
// administrateur) sont affichés tels quels, traduits.
const { t, locale } = useI18n();
const state = ref<RolesState | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const draft = reactive({ key: "", name: "", permissions: [] as string[] });
const editing = ref<string | null>(null);
// Identifiant d'un nouveau rôle proposé d'après son nom tant qu'il n'a pas été modifié.
let proposedKey = "";
watch(
  () => draft.name,
  (name) => {
    if (editing.value || (draft.key && draft.key !== proposedKey)) return;
    draft.key = proposedKey = internalKeyFrom(name);
  },
);
const grant = reactive({ login: "", role: "" });
const mapping = reactive({ group_dn: "", role: "" });
const customRoles = computed(() => state.value?.roles.filter((r) => !r.built_in) ?? []);
// Les clés de permission contiennent un point, lu par vue-i18n comme un chemin : « settings.manage » → settings_manage.
function permissionLabel(permission: string) {
  return t(`app.permissions.${permission.replace(".", "_")}`);
}
function roleName(key: string) {
  const role = state.value?.roles.find((r) => r.key === key);
  return role ? (role.name_i18n[locale.value] ?? role.name) : key;
}
async function load() {
  try {
    state.value = await api<RolesState>("/app/admin/roles");
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
// Retour à côté du bouton ou du formulaire (il tombait en haut de la page, loin des formulaires
// du bas) ; un rôle, une attribution ou une liaison retirés quittent leur liste : le retour s'affiche en tête de la liste.
// `role` : rôle touché par une attribution ou un retrait ; s'il porte le droit d'approuver et n'a plus aucun membre
// joignable par e-mail, le message le dit.
const fb = useActionFeedback();
async function act(key: string, call: () => Promise<unknown>, done: string, role?: string) {
  fb.clear();
  try {
    await call();
    await load();
    const touched = role ? state.value?.roles.find((r) => r.key === role) : undefined;
    fb.ok(
      key,
      touched?.approvers_unreachable
        ? `${t(done)} ${t("app.roles.approvers_unreachable_after", { role: roleName(touched.key) })}`
        : t(done),
    );
    return true;
  } catch (e) {
    const reason = e instanceof ApiError ? (e.payload as { reason?: string } | null)?.reason : undefined;
    fb.failWith(
      key,
      // Identifiant ou rôle inconnu (404) : « introuvable », comme partout (common.not_found), jamais « Une erreur est
      // survenue » (geste réel du 02/12) ; sans dire si le compte existe dans une autre entité.
      reason
        ? t(`app.roles.refused.${reason}`)
        : errorMessage(e, t("common.error"), t("app.forbidden"), t("common.not_found")),
    );
    return false;
  }
}
function edit(key: string | null) {
  editing.value = key;
  const role = key ? state.value?.roles.find((r) => r.key === key) : undefined;
  draft.key = role?.key ?? "";
  draft.name = role ? (role.name_i18n[locale.value] ?? role.name) : "";
  draft.permissions = [...(role?.permissions ?? [])];
}
function saveRole() {
  const body = {
    role: { key: draft.key, name_i18n: { [locale.value]: draft.name }, permissions: draft.permissions },
  };
  const target = editing.value;
  void act(
    "role-form",
    () =>
      target
        ? api(`/app/admin/roles/${target}`, { method: "PATCH", body: JSON.stringify(body) })
        : api("/app/admin/roles", { method: "POST", body: JSON.stringify(body) }),
    "app.roles.saved",
  ).then((ok) => ok && edit(null));
}
function removeRole(key: string) {
  if (window.confirm(t("app.roles.confirm_delete", { role: roleName(key) })))
    void act("roles", () => api(`/app/admin/roles/${key}`, { method: "DELETE" }), "app.roles.deleted");
}
function assign() {
  void act(
    "assign-form",
    () => api("/app/admin/role_assignments", { method: "POST", body: JSON.stringify(grant) }),
    "app.roles.assigned",
    grant.role,
  ).then((ok) => ok && (grant.login = ""));
}
function revoke(user: string, role: string) {
  void act(
    "assignments",
    () => api(`/app/admin/users/${user}/roles/${role}`, { method: "DELETE" }),
    "app.roles.revoked",
    role,
  );
}
// Compte de secours verrouillé après 10 échecs (SECU-08) : déblocage par un autre administrateur, journalisé.
function resetTwoFactor(user: string, name: string) {
  if (!window.confirm(t("app.roles.reset_two_factor_confirm", { name }))) return;
  void act(
    `user:${user}`,
    () => api(`/app/admin/users/${user}/reset_two_factor`, { method: "POST" }),
    "app.roles.two_factor_reset",
  );
}
function unlock(user: string) {
  void act(
    `user:${user}`,
    () => api(`/app/admin/users/${user}/unlock`, { method: "POST" }),
    "app.roles.unlocked",
  );
}
function addMapping() {
  void act(
    "mapping-form",
    () => api("/app/admin/group_role_mappings", { method: "POST", body: JSON.stringify(mapping) }),
    "app.roles.mapped",
  ).then((ok) => ok && (mapping.group_dn = ""));
}
function removeMapping(id: string) {
  void act(
    "mappings",
    () => api(`/app/admin/group_role_mappings/${id}`, { method: "DELETE" }),
    "app.roles.unmapped",
  );
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="roles">
    <h1>{{ t("app.roles.title") }}</h1>
    <p class="muted">{{ t("app.roles.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <template v-if="state">
      <h3>{{ t("app.roles.roles") }}</h3>
      <ActionFeedback :feedback="fb" at="roles" />
      <ScrollRegion :label="t('app.roles.roles')">
        <table class="table" data-testid="role-list">
          <thead>
            <tr>
              <th>{{ t("app.roles.role") }}</th>
              <th>{{ t("app.roles.permissions") }}</th>
              <th>{{ t("app.roles.users") }}</th>
              <th>
                <span class="visually-hidden">{{ t("app.desk.actions") }}</span>
              </th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="role in state.roles" :key="role.key" :data-role="role.key">
              <td>
                {{ roleName(role.key) }}
                <span v-if="role.built_in" class="tag">{{ t("app.roles.built_in") }}</span>
              </td>
              <td>
                <span v-for="p in role.permissions" :key="p" class="tag">{{ permissionLabel(p) }}</span>
              </td>
              <td>
                {{ role.users_count }}
                <span v-if="role.approvers_unreachable" class="role-warning" data-testid="role-unreachable">{{
                  t("app.roles.approvers_unreachable")
                }}</span>
              </td>
              <td>
                <template v-if="!role.built_in">
                  <button type="button" class="link" @click="edit(role.key)">
                    {{ t("app.roles.edit") }}
                  </button>
                  <button type="button" class="link" @click="removeRole(role.key)">
                    {{ t("app.remove") }}
                  </button>
                </template>
              </td>
            </tr>
          </tbody>
        </table>
      </ScrollRegion>
      <form class="panel" data-testid="role-form" @submit.prevent="saveRole">
        <h3>{{ editing ? t("app.roles.edit_title", { role: roleName(editing) }) : t("app.roles.new") }}</h3>
        <label>
          {{ t("app.roles.name") }}
          <input v-model="draft.name" name="name" required />
        </label>
        <!-- Identifiant du rôle proposé d'après le nom, replié sous « Avancé ». -->
        <AdvancedKey
          v-if="!editing"
          id="role-key"
          v-model="draft.key"
          name="key"
          :label="t('app.roles.key')"
          :pattern="INTERNAL_KEY_PATTERN"
          required
        />
        <fieldset>
          <legend>{{ t("app.roles.permissions") }}</legend>
          <label v-for="p in state.permissions" :key="p" class="check">
            <input
              v-model="draft.permissions"
              type="checkbox"
              :value="p"
              :disabled="!state.grantable.includes(p)"
            />
            {{ permissionLabel(p) }}
          </label>
        </fieldset>
        <div class="actions">
          <button type="submit" class="button">{{ t("app.save") }}</button>
          <button v-if="editing" type="button" class="link" @click="edit(null)">
            {{ t("app.desk.cancel") }}
          </button>
          <ActionFeedback :feedback="fb" at="role-form" />
        </div>
      </form>

      <h3>{{ t("app.roles.assignments") }}</h3>
      <form class="filters" data-testid="assign-form" @submit.prevent="assign">
        <label>
          {{ t("app.roles.login") }}
          <input v-model="grant.login" name="login" required autocomplete="off" />
        </label>
        <label>
          {{ t("app.roles.role") }}
          <select v-model="grant.role" name="role" required>
            <option v-for="role in state.roles" :key="role.key" :value="role.key">
              {{ roleName(role.key) }}
            </option>
          </select>
        </label>
        <button type="submit" class="button button--small">{{ t("app.roles.assign") }}</button>
        <ActionFeedback :feedback="fb" at="assign-form" />
      </form>
      <ActionFeedback :feedback="fb" at="assignments" />
      <ScrollRegion :label="t('app.roles.assignments')">
        <table class="table" data-testid="assignment-list">
          <tbody>
            <tr v-for="row in state.assignments" :key="row.user.public_id" :data-login="row.user.login">
              <td>
                <span data-testid="assignment-user">
                  {{ row.user.name }} <span class="muted">({{ row.user.login }})</span>
                </span>
                <!-- État et actions sous le nom, espacés (tour du CDC du 28/11, ADM-09) : collés à l'identifiant avant. -->
                <div class="cell-actions" data-testid="assignment-actions">
                  <span v-if="!row.user.active" class="tag">{{ t("app.roles.inactive") }}</span>
                  <template v-if="row.user.locked">
                    <span class="tag" data-testid="locked">{{ t("app.roles.locked") }}</span>
                    <button
                      v-if="row.user.public_id !== state.me"
                      type="button"
                      class="button button--small"
                      :aria-label="t('app.roles.unlock_label', { name: row.user.name })"
                      @click="unlock(row.user.public_id)"
                    >
                      {{ t("app.roles.unlock") }}
                    </button>
                  </template>
                  <!-- Remise à zéro de la double authentification (relecture de sécurité du 27/11, M1). -->
                  <button
                    v-if="row.user.two_factor_resettable && row.user.public_id !== state.me"
                    type="button"
                    class="button button--small button--ghost"
                    data-testid="reset-two-factor"
                    :aria-label="t('app.roles.reset_two_factor_label', { name: row.user.name })"
                    @click="resetTwoFactor(row.user.public_id, row.user.name)"
                  >
                    {{ t("app.roles.reset_two_factor") }}
                  </button>
                  <ActionFeedback :feedback="fb" :at="`user:${row.user.public_id}`" />
                </div>
              </td>
              <td>
                <span v-for="r in row.roles" :key="r.key" class="tag">
                  {{ roleName(r.key) }}
                  <!-- Groupe nommé, DN complet en infobulle (28/11). -->
                  <template v-if="r.source === 'ad_group'">
                    · {{ t("app.roles.via_group") }}
                    <span v-if="r.group" data-testid="group-name" :title="r.group">{{
                      groupName(r.group)
                    }}</span>
                  </template>
                  <template v-else-if="r.source === 'sso_group'">
                    · {{ t("app.roles.via_sso_group") }}</template
                  >
                  <button
                    v-if="r.source === 'manual' && row.user.public_id !== state.me"
                    type="button"
                    class="link"
                    :aria-label="t('app.roles.revoke_label', { role: roleName(r.key), name: row.user.name })"
                    @click="revoke(row.user.public_id, r.key)"
                  >
                    ×
                  </button>
                </span>
              </td>
            </tr>
          </tbody>
        </table>
      </ScrollRegion>

      <h3>{{ t("app.roles.groups") }}</h3>
      <p class="muted">{{ t("app.roles.groups_intro") }}</p>
      <form class="filters" data-testid="mapping-form" @submit.prevent="addMapping">
        <label>
          {{ t("app.roles.group_dn") }}
          <!-- Choix parmi les groupes déjà connus de l'entité, ou saisie libre du DN (option b). -->
          <input
            v-model="mapping.group_dn"
            name="group_dn"
            list="known-groups"
            required
            autocomplete="off"
            aria-describedby="group-dn-hint"
            placeholder="cn=…,ou=groups,dc=…"
          />
          <datalist id="known-groups">
            <option v-for="dn in state.known_groups" :key="dn" :value="dn" :label="groupName(dn)" />
          </datalist>
          <!-- Décision d'Axionyx du 28/11 12h46 : la liste ne montre que ce que l'entité possède déjà. -->
          <small id="group-dn-hint" class="muted">{{ t("app.roles.group_dn_hint") }}</small>
        </label>
        <label>
          {{ t("app.roles.role") }}
          <select v-model="mapping.role" name="mapping_role" required>
            <option v-for="role in state.roles" :key="role.key" :value="role.key">
              {{ roleName(role.key) }}
            </option>
          </select>
        </label>
        <button type="submit" class="button button--small">{{ t("app.roles.map") }}</button>
        <ActionFeedback :feedback="fb" at="mapping-form" />
      </form>
      <ActionFeedback :feedback="fb" at="mappings" />
      <ul class="plain" data-testid="mapping-list">
        <li v-for="m in state.group_mappings" :key="m.public_id">
          <!-- Nom du groupe (premier RDN décodé, casse d'origine si connue), jamais le DN brut ; DN complet en infobulle. -->
          <span data-testid="group-name" :title="m.group_dn_display || m.group_dn">{{
            groupName(m.group_dn_display || m.group_dn)
          }}</span>
          → {{ roleName(m.role) }}
          <button type="button" class="link" @click="removeMapping(m.public_id)">
            {{ t("app.remove") }}
          </button>
        </li>
      </ul>
      <p v-if="customRoles.length === 0" class="muted">{{ t("app.roles.no_custom") }}</p>
      <SsoSettings />
    </template>
  </section>
</template>
