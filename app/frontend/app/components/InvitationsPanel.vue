<script setup lang="ts">
import { onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { useRouter } from "vue-router";
import { api } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import { formatInZone } from "@/lib/datetime";
import { wallClockInZone } from "@/lib/zoned";
import type { InboundInvitation } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Invitations Outlook à confirmer (INT-11, VIS-15) : réunions envoyées par l'hôte à la boîte dédiée. Rien ne devient
// une visite sans lui : « Créer la visite » ouvre le formulaire prérempli ; une modification ou une annulation de la
// réunion s'applique à la visite déjà créée d'un clic ; « Écarter » oublie la proposition.
const emit = defineEmits<{ (e: "changed"): void }>();
const { t, locale } = useI18n();
const router = useRouter();
const invitations = ref<InboundInvitation[]>([]);
// Retour visible : la proposition traitée quitte la liste, le succès s'affiche en tête de la liste
// (là où elle était) ; un échec reste sur sa ligne.
const fb = useActionFeedback();
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
async function load() {
  try {
    invitations.value = (await api<{ invitations: InboundInvitation[] }>("/app/invitations")).invitations;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
function when(invitation: InboundInvitation) {
  // Fuseau du site (VIS-15), jamais celui du navigateur : 10:00 Europe/Zurich reste 10:00 dans un navigateur en UTC.
  const zone = invitation.time_zone ?? invitation.visit?.time_zone ?? "UTC";
  return invitation.starts_at
    ? formatInZone(invitation.starts_at, locale.value, zone)
    : t("app.invitations.no_time");
}
async function apply(invitation: InboundInvitation) {
  const visit = invitation.visit;
  if (!visit) return;
  fb.clear();
  try {
    if (invitation.kind === "cancel") {
      await api(`/app/visits/${visit.public_id}?invitation=${encodeURIComponent(invitation.id)}`, {
        method: "DELETE",
      });
    } else {
      const local = invitation.starts_at ? wallClockInZone(invitation.starts_at, visit.time_zone) : null;
      await api(`/app/visits/${visit.public_id}`, {
        method: "PATCH",
        body: JSON.stringify({
          invitation: invitation.id,
          visit: {
            scheduled_at: local ? `${local.date} ${local.time}` : undefined,
            duration_min: invitation.duration_min ?? undefined,
          },
        }),
      });
    }
    emit("changed");
    fb.ok(
      "list",
      t(
        invitation.kind === "cancel"
          ? "app.feedback.invitation_cancel_applied"
          : "app.feedback.invitation_applied",
      ),
    );
  } catch (e) {
    fb.fail(`row:${invitation.id}`, e);
  }
  await load();
}
async function dismiss(invitation: InboundInvitation) {
  fb.clear();
  try {
    await api(`/app/invitations/${invitation.id}/dismiss`, { method: "POST" });
    fb.ok("list", t("app.feedback.invitation_dismissed"));
  } catch (e) {
    fb.fail(`row:${invitation.id}`, e);
  }
  await load();
}
onMounted(load);
</script>
<template>
  <section v-if="invitations.length || fb.state.kind || loadError" class="panel" data-testid="invitations">
    <h3>{{ t("app.invitations.title") }}</h3>
    <p class="muted">{{ t("app.invitations.intro") }}</p>
    <ActionFeedback :feedback="fb" at="list" />
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <ul class="list">
      <li v-for="invitation in invitations" :key="invitation.id" data-testid="invitation">
        <strong>{{ invitation.subject ?? t("app.invitations.no_subject") }}</strong>
        — {{ when(invitation) }}
        <span v-if="invitation.kind === 'cancel'" class="tag">{{ t("app.invitations.cancelled") }}</span>
        <span v-else-if="invitation.visit" class="tag">{{ t("app.invitations.updated") }}</span>
        <p v-if="!invitation.authenticated" class="flash flash--warning" data-testid="unauthenticated">
          {{ t("app.invitations.unauthenticated_warning") }}
        </p>
        <p class="muted">
          {{
            invitation.visitors.length
              ? invitation.visitors.map((v) => v.name ?? v.email).join(", ")
              : t("app.invitations.no_visitor")
          }}
        </p>
        <button
          v-if="!invitation.visit && invitation.kind === 'request'"
          type="button"
          class="button button--small"
          @click="router.push({ path: '/visits/new', query: { invitation: invitation.id } })"
        >
          {{ t("app.invitations.create") }}
        </button>
        <button
          v-else-if="invitation.visit"
          type="button"
          class="button button--small"
          data-action="apply"
          @click="apply(invitation)"
        >
          {{
            invitation.kind === "cancel"
              ? t("app.invitations.apply_cancel")
              : t("app.invitations.apply_update")
          }}
        </button>
        <button type="button" class="link" data-action="dismiss" @click="dismiss(invitation)">
          {{ t("app.invitations.dismiss") }}
        </button>
        <ActionFeedback :feedback="fb" :at="`row:${invitation.id}`" />
      </li>
    </ul>
  </section>
</template>
