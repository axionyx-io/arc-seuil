<script setup lang="ts">
import { computed, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { formatInAppZone } from "@/lib/datetime";
import type { PolicyRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Règlements de l'entité (ADM-07) : un groupe par type (les versions d'un type se suivent, une seule en vigueur). La
// version en vigueur est en tête, marquée et datée ; les versions précédentes sont repliées avec leurs signatures
// (deux lignes au même titre ne se distinguaient que par « v1 » et « v2 »).
const { t, locale } = useI18n();
const policies = ref<PolicyRow[]>([]);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
async function load() {
  try {
    policies.value = (await api<{ policies: PolicyRow[] }>("/app/admin/policies")).policies;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
const KIND_ORDER: PolicyRow["kind"][] = ["internal", "safety", "privacy"];
interface OlderVersion {
  policy: PolicyRow;
  replacedAt: string | null;
}
const groups = computed(() =>
  KIND_ORDER.map((kind) => {
    const versions = policies.value.filter((p) => p.kind === kind).sort((a, b) => b.version - a.version);
    if (!versions.length) return null;
    const current = versions.find((p) => p.active) ?? versions[0];
    // Remplacée le : date de création de la version qui la suit.
    const older: OlderVersion[] = versions
      .filter((p) => p !== current)
      .map((policy) => ({
        policy,
        replacedAt: versions.find((p) => p.version === policy.version + 1)?.created_at ?? null,
      }));
    return {
      kind,
      current,
      older,
      olderSignatures: older.reduce((sum, o) => sum + o.policy.signatures_count, 0),
    };
  }).filter((g) => g !== null),
);
function day(iso: string | null | undefined) {
  return iso ? formatInAppZone(iso, locale.value, { year: "numeric", month: "short", day: "numeric" }) : "—";
}
onMounted(load);
</script>
<template>
  <section class="panel">
    <div class="panel__head">
      <h1>{{ t("app.admin.policies") }}</h1>
      <RouterLink class="button button--small" to="/admin/policies/new">{{
        t("app.admin.new_policy")
      }}</RouterLink>
    </div>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <table v-if="groups.length" class="table" data-testid="policies">
      <thead>
        <tr>
          <th>{{ t("app.admin.policy_title") }}</th>
          <th>{{ t("app.admin.policy_kind") }}</th>
          <th>{{ t("app.admin.version") }}</th>
          <th>{{ t("app.admin.signatures") }}</th>
        </tr>
      </thead>
      <tbody v-for="group in groups" :key="group.kind" data-testid="policy-group" :data-kind="group.kind">
        <tr data-testid="policy-current">
          <td>
            <RouterLink :to="`/admin/policies/${group.current.public_id}`">{{
              group.current.title
            }}</RouterLink>
          </td>
          <td>{{ t(`app.admin.policy_kinds.${group.kind}`) }}</td>
          <td>
            v{{ group.current.version }}
            <span v-if="group.current.active" class="tag">{{ t("app.admin.policy_in_force") }}</span>
            <span class="cell-sub">{{
              t("app.admin.policy_created_on", { date: day(group.current.created_at) })
            }}</span>
          </td>
          <td>{{ group.current.signatures_count }}</td>
        </tr>
        <tr v-if="group.older.length">
          <td colspan="4">
            <details data-testid="policy-older">
              <summary>
                {{
                  t("app.admin.policy_older", {
                    n: group.older.length,
                    signatures: t("app.admin.policy_signatures", group.olderSignatures),
                  })
                }}
              </summary>
              <ul class="list">
                <li v-for="older in group.older" :key="older.policy.public_id">
                  <RouterLink :to="`/admin/policies/${older.policy.public_id}`"
                    >v{{ older.policy.version }} — {{ older.policy.title }}</RouterLink
                  >
                  <span class="muted">
                    · {{ t("app.admin.policy_created_on", { date: day(older.policy.created_at) }) }}
                    <template v-if="older.replacedAt">
                      · {{ t("app.admin.policy_replaced_on", { date: day(older.replacedAt) }) }}
                    </template>
                    · {{ t("app.admin.policy_signatures", older.policy.signatures_count) }}
                  </span>
                </li>
              </ul>
            </details>
          </td>
        </tr>
      </tbody>
    </table>
  </section>
</template>
