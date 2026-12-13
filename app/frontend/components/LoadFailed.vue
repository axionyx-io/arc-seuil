<script setup lang="ts">
import { computed } from "vue";
import { useI18n } from "vue-i18n";
import { ApiError, errorMessage } from "@/lib/api";
import Icon from "@/components/Icon.vue";
// Lecture (GET) qui a échoué (DISP-02, §7.5 ; décision d'Axionyx du 28/11, lot C) : jamais une liste vide muette ni un
// écran blanc. Réponse perdue en route (NetworkError, ou réponse illisible) : « Réponse non reçue » et « Réessayer ».
// Refus du serveur (403, 404) : son message, sans « Réessayer » (relancer ne change rien) ; autre erreur du serveur :
// message générique et « Réessayer ». Partagé par le back-office, le kiosque et le lien visiteur (jetons communs).
// `hint` : phrase qui suit « Réponse non reçue » (kiosque : « Adressez-vous à l'accueil. », le visiteur ne règle pas
// la connexion de la tablette).
// `space="kiosk"` : la borne dit ses propres refus (« Cette tablette ne peut
// pas faire cela. », « Sans rendez-vous ? », « Introuvable sur cette tablette. »), jamais le texte du back-office
// (« Vous n'avez pas les droits… », « … avec votre compte »), le visiteur n'ayant ni droits ni compte.
const props = defineProps<{ error: unknown; notFound?: boolean; hint?: string; space?: "app" | "kiosk" }>();
const emit = defineEmits<{ (e: "retry"): void }>();
const { t } = useI18n();
const lost = computed(() => !(props.error instanceof ApiError));
const final = computed(
  () => props.error instanceof ApiError && (props.error.status === 403 || props.error.status === 404),
);
function kioskRefusal(error: ApiError): string | undefined {
  if (error.status === 403)
    return (error.payload as { error?: string } | null)?.error === "expected_only"
      ? t("kiosk.expected_only")
      : t("kiosk.errors.forbidden");
  if (error.status === 404) return t("kiosk.errors.not_found");
  // Limite de débit de la tablette : jamais présentée comme une panne.
  if (error.status === 429) return t("kiosk.wait_seconds");
  return undefined;
}
const title = computed(() => {
  if (lost.value) return t("common.load_failed.title");
  if (props.space === "kiosk" && props.error instanceof ApiError) {
    const refusal = kioskRefusal(props.error);
    if (refusal) return refusal;
  }
  return errorMessage(
    props.error,
    t("common.error"),
    t("app.forbidden"),
    props.notFound ? t("common.not_found") : undefined,
  );
});
</script>
<template>
  <div class="load-failed" role="alert" data-testid="load-failed">
    <Icon name="alert" :size="20" />
    <p class="load-failed__text">
      <strong>{{ title }}</strong>
      <!-- Espace écrit : le compilateur avalait celui du gabarit (« reçueVérifiez », lu ainsi par un lecteur d'écran). -->
      <span v-if="lost">{{ ` ${props.hint ?? t("common.load_failed.hint")}` }}</span>
    </p>
    <button
      v-if="!final"
      type="button"
      class="button button--ghost load-failed__retry"
      @click="emit('retry')"
    >
      {{ t("common.load_failed.retry") }}
    </button>
  </div>
</template>
