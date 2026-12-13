<script setup lang="ts">
import { computed, ref } from "vue";
import { useI18n } from "vue-i18n";
import { ACTION_SCREENS, useKioskStore } from "@/kiosk/stores/kiosk";
import { available } from "@/kiosk/screens";
import { tr } from "@/kiosk/lib/translate";
import { inlineRich } from "@/kiosk/lib/rich";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import RemoteQr from "@/kiosk/components/RemoteQr.vue";
import type { KioskAction } from "@/kiosk/types";
// Accueil (KIO-01) : choix de l'entité sur un accueil partagé, puis de l'action. Une action dont l'écran
// n'existe pas encore reste visible mais inactive.
const { t } = useI18n();
const store = useKioskStore();
const welcome = computed(() => tr(store.theme?.texts.welcome, store.locale, t("kiosk.welcome")));
// Contenu riche (V2 point 15) : accueil du site mis en forme (HTML du rendu serveur, mis en ligne pour le titre).
const welcomeHtml = computed(() => inlineRich(tr(store.theme?.texts_html?.welcome, store.locale, "")));
// KIO-13 : en mode « visiteurs attendus uniquement », le visiteur sans rendez-vous est renvoyé vers l'accueil.
// V2-1 : plus de pointage des employés au kiosque, quel que soit l'ancien réglage.
// V2-2 : « Je suis déjà venu·e » (e-mail), après « J'ai un rendez-vous ».
const actions = computed<KioskAction[]>(() =>
  store.tenant?.expected_only
    ? ["announced", "returning", "leaving"]
    : ["announced", "returning", "unannounced", "leaving"],
);
// KIO-14 : « Continuer sur mon téléphone » (tablette seulement) ; sur le téléphone, ni départ, ni nouveau QR.
const showRemote = ref(false);
// Jumeau du Studio (mode design) : l'offre est montrée comme sur la tablette réelle, mais inactive (V2-17 F, tablette =
// jumeau) ; l'aperçu ADM-08 seul ne la montre pas. KIO-14 : jamais en installation interne (V2, « aucun lien externe »),
// jumeau compris ; le serveur refuse aussi.
const design = computed(() => !!store.context?.preview?.design);
const remoteOffered = computed(
  () =>
    store.context?.remote_allowed === true &&
    (design.value || (!store.preview && !store.remote && !!store.context?.kiosk)),
);
function enabled(action: KioskAction) {
  if (store.preview && action !== "unannounced") return false;
  // Téléphone (KIO-14) : ni départ, ni « déjà venu·e » (aucune reconnaissance ni dispense hors de la tablette, 22h00).
  if (store.remote && (action === "leaving" || action === "returning")) return false;
  return available(ACTION_SCREENS[action]) && (action !== "unannounced" || store.visitorTypes.length > 0);
}
</script>
<template>
  <!-- Site partagé : le lien de l'accueil ramène au choix de l'entreprise et le dit. -->
  <!-- V2-17 F : mise en page publiée (gabarit et zones) une fois l'entité connue ; choix de l'entité : rendu d'avant. -->
  <KioskFrame
    :title="welcome"
    :title-html="welcomeHtml"
    :layout="store.tenant && !store.remoteDone ? store.tenant.appearance?.layout : null"
    :back="store.sharedReception && !!store.tenant"
    :back-label="t('kiosk.change_entity')"
    @back="store.reset()"
  >
    <p v-if="store.updatedNotice" class="kiosk-notice" role="status" data-testid="kiosk-updated">
      {{ t("kiosk.updated_restart") }}
    </p>
    <template v-if="!store.tenant">
      <h2 data-testid="entity-choice">{{ t("kiosk.choose_entity") }}</h2>
      <button
        v-for="tenant in store.tenants"
        :key="tenant.public_id"
        type="button"
        class="kiosk-choice"
        :disabled="store.updating"
        :style="{ '--primary': tenant.theme?.colors.primary ?? tenant.colors?.primary ?? '#1f4e79' }"
        @click="store.chooseTenant(tenant.public_id)"
      >
        {{ tenant.name }}
      </button>
    </template>
    <p v-else-if="store.remoteDone" class="kiosk-notice" data-testid="remote-done">
      {{ t("kiosk.remote.done") }}
    </p>
    <template v-else>
      <h2 data-testid="action-choice">{{ t("kiosk.choose_action") }}</h2>
      <button
        v-for="action in actions"
        :key="action"
        type="button"
        class="kiosk-choice"
        :data-action="action"
        :disabled="store.updating || !enabled(action)"
        @click="store.chooseAction(action)"
      >
        {{ t(`kiosk.${action}`) }}
      </button>
      <p v-if="store.tenant.expected_only" class="kiosk-notice" data-testid="expected-only">
        {{ t("kiosk.expected_only") }}
      </p>
      <button
        v-if="remoteOffered"
        type="button"
        class="kiosk-choice"
        :disabled="store.updating || design"
        data-action="remote"
        @click="showRemote = true"
      >
        {{ t("kiosk.remote.offer") }}
      </button>
      <RemoteQr v-if="showRemote" @close="showRemote = false" />
    </template>
  </KioskFrame>
</template>
