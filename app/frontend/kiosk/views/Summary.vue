<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { tr } from "@/kiosk/lib/translate";
import { inlineRich } from "@/kiosk/lib/rich";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import { api } from "@/lib/api";
import LoadFailed from "@/components/LoadFailed.vue";
import PrivacyPanel from "@/kiosk/components/PrivacyPanel.vue";
// Récapitulatif (KIO-06) : hôte prévenu (NOT-01), lieu d'attente et consignes du site, texte de fin de
// l'entité, QR de sortie à photographier (substitut du badge au lot 1, KIO-07). V2-5 : il reste affiché
// jusqu'à « Terminer » ou jusqu'au retour de la coquille après 5 min sans geste ; aucun compte à rebours.
// « Imprimer mon badge » (REC-07) : étiquette PDF ouverte par l'iPad, imprimée par AirPrint, QR de sortie compris.
const { t, locale } = useI18n();
const store = useKioskStore();
// Textes du site (V2 point 15) : HTML de notre rendu serveur assaini (seule source des v-html), sinon texte brut.
// Arrivée enregistrée : textes de sa réponse (hôte, prénom d'un visiteur identifié). Jumeau du Studio (mode design, aucune
// arrivée) : textes de l'entité affichée, brouillon compris (part « texts »), pour voir chaque saisie où elle se lit.
const design = computed(() => !store.result && !!store.preview?.design);
type Shown = { text: string | null; html: string | null };
function siteText(key: "waiting_area" | "instructions" | "badge_instructions"): Shown {
  if (store.result) {
    return { text: store.result[key] ?? null, html: store.result[`${key}_html`] ?? null };
  }
  if (!design.value) return { text: null, html: null };
  const tenant = store.tenant;
  return {
    text: tr(tenant?.site_texts?.[key], store.locale, "") || null,
    html: tr(tenant?.site_texts_html?.[key], store.locale, "") || null,
  };
}
const waiting = computed(() => siteText("waiting_area"));
const waitingHtml = computed(() => inlineRich(waiting.value.html));
// « Merci de patienter : {place} » : la phrase traduite autour du lieu mis en forme.
const waitingSentence = computed(() => t("kiosk.summary_waiting", { place: "\u0001" }).split("\u0001"));
const instructions = computed(() => siteText("instructions"));
const badge = computed(() => siteText("badge_instructions"));
const farewell = computed(
  () => store.result?.farewell || tr(store.theme?.texts.farewell, store.locale, t("kiosk.farewell")),
);
const farewellHtml = computed(() =>
  inlineRich(
    store.result ? store.result.farewell_html : tr(store.theme?.texts_html?.farewell, store.locale, ""),
  ),
);
// Activité du visiteur DANS le récapitulatif (défiler au doigt, à la molette ou au clavier, toucher) : un geste remet à
// zéro le minuteur unique de 5 min du store (Axionyx, 29/11 02h13 ; V2-5).
function activity() {
  store.touch();
}
function onZoneScroll() {
  measureMore();
  activity();
}
// Texte de confidentialité ouvert puis refermé (RGPD-03, pré-annoncé) : deux gestes.
function privacyToggled() {
  store.touch();
}
// Wi-Fi d'un visiteur sans adresse (Q-L2-4) : l'identifiant est créé en job, interrogé toutes les 2 s.
const wifi = ref<{ ssid: string; password: string; qr: string; auth?: string } | null>(null);
let wifiTimer: ReturnType<typeof setInterval> | undefined;
// Interrogation sans réponse (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer » ; avant, l'interrogation
// s'arrêtait et l'écran ne montrait jamais le Wi-Fi, sans rien dire.
const wifiFailed = ref<unknown>(null);
function startWifi() {
  wifiFailed.value = null;
  if (wifiTimer) clearInterval(wifiTimer);
  void pollWifi();
  wifiTimer = setInterval(pollWifi, 2000);
}
async function pollWifi() {
  const url = store.result?.wifi?.url;
  if (!url || wifi.value) return;
  try {
    const result = await api<{ status: string; ssid: string; password: string; qr: string; auth?: string }>(
      url,
    );
    if (result.status === "ready") {
      wifi.value = result;
      if (wifiTimer) clearInterval(wifiTimer);
    }
  } catch (e) {
    if (wifiTimer) clearInterval(wifiTimer);
    wifiFailed.value = e;
  }
}
// Repère de défilement : dégradé en bas de la zone tant qu'il reste du contenu dessous ;
// relu au défilement, au redimensionnement et quand le contenu change (Wi-Fi affiché, langue).
const zone = ref<HTMLElement | null>(null);
const more = ref(false);
function measureMore() {
  const el = zone.value;
  more.value = !!el && el.scrollTop + el.clientHeight < el.scrollHeight - 1;
}
let resizeObserver: ResizeObserver | undefined;
let mutationObserver: MutationObserver | undefined;
function finish() {
  store.reset();
  locale.value = store.locale;
}
onMounted(() => {
  if (store.result?.wifi?.mode === "screen") startWifi();
  measureMore();
  if (zone.value && typeof ResizeObserver !== "undefined") {
    resizeObserver = new ResizeObserver(measureMore);
    resizeObserver.observe(zone.value);
  }
  if (zone.value && typeof MutationObserver !== "undefined") {
    mutationObserver = new MutationObserver(measureMore);
    mutationObserver.observe(zone.value, { childList: true, subtree: true, characterData: true });
  }
});
onBeforeUnmount(() => {
  resizeObserver?.disconnect();
  mutationObserver?.disconnect();
  if (wifiTimer) clearInterval(wifiTimer);
  wifi.value = null;
});
</script>
<template>
  <KioskFrame :title="t('kiosk.summary_title')">
    <!-- Contenu du récapitulatif dans SA zone qui défile ; « Terminer » reste dessous, toujours visible, 24 px au-dessus
         du bas de la carte (défaut d'Axionyx du 29/11, 01h24 ; décision de 01h42). Zone focalisable et nommée : Tab
         puis flèches ou Fin la font défiler au clavier. -->
    <div
      ref="zone"
      class="kiosk-summary__scroll"
      :class="{ 'kiosk-summary__scroll--more': more }"
      data-testid="summary"
      :data-more="more ? 'true' : 'false'"
      tabindex="0"
      role="region"
      :aria-label="t('kiosk.summary_title')"
      @scroll.passive="onZoneScroll"
      @wheel.passive="activity"
      @touchstart.passive="activity"
      @pointerdown="activity"
      @keydown="activity"
    >
      <p class="kiosk-lead">
        {{
          store.result?.host.notified
            ? t("kiosk.summary_host", { host: store.result?.host.name })
            : t("kiosk.summary_host_reception", { host: store.result?.host.name })
        }}
      </p>
      <!-- QR de sortie EN HAUT, juste après l'hôte prévenu : toujours entier et net à l'arrivée, hors du repère de
           défilement (décision du 29/11, 02h05) ; les consignes longues viennent ensuite et défilent. -->
      <figure v-if="store.result?.departure_qr" class="kiosk-qr">
        <img :src="store.result.departure_qr" :alt="t('kiosk.departure_qr')" data-testid="departure-qr" />
        <figcaption>{{ t("kiosk.departure_qr_hint") }}</figcaption>
      </figure>
      <!-- Lieu d'attente, consignes, consigne de badge : HTML de RichText::HtmlRenderer (serveur, assaini), sinon texte. -->
      <!-- eslint-disable vue/no-v-html -->
      <p v-if="waitingHtml" data-testid="waiting-area">
        {{ waitingSentence[0] }}<span class="kiosk-rich" v-html="waitingHtml" />{{ waitingSentence[1] }}
      </p>
      <p v-else-if="waiting.text" data-testid="waiting-area">
        {{ t("kiosk.summary_waiting", { place: waiting.text }) }}
      </p>
      <div
        v-if="instructions.html"
        class="kiosk-instructions kiosk-rich"
        data-testid="instructions"
        v-html="instructions.html"
      />
      <p v-else-if="instructions.text" class="kiosk-instructions" data-testid="instructions">
        {{ instructions.text }}
      </p>
      <div
        v-if="badge.html"
        class="kiosk-instructions kiosk-rich"
        data-testid="badge-instructions"
        v-html="badge.html"
      />
      <!-- eslint-enable vue/no-v-html -->
      <p v-else-if="badge.text" class="kiosk-instructions" data-testid="badge-instructions">
        {{ badge.text }}
      </p>
      <p v-if="store.result?.wifi?.mode === 'email'" data-testid="wifi-sent">{{ t("kiosk.wifi_sent") }}</p>
      <p v-if="store.result?.wifi?.mode === 'sms_simulated'" data-testid="wifi-sent-sms-simulated">
        {{ t("kiosk.wifi_sent_sms_simulated") }}
      </p>
      <p v-if="store.result?.wifi?.mode === 'sms'" data-testid="wifi-sent-sms">
        {{ t("kiosk.wifi_sent_sms") }}
      </p>
      <p v-if="store.result?.wifi?.mode === 'sms_demo_email'" data-testid="wifi-sent-sms">
        {{ t("kiosk.wifi_sent_sms") }}
        <small data-testid="sms-demo-note">{{ t("kiosk.wifi_sent_sms_demo_note") }}</small>
      </p>
      <LoadFailed
        v-if="wifiFailed && !wifi"
        space="kiosk"
        :error="wifiFailed"
        :hint="t('kiosk.degraded')"
        @retry="startWifi"
      />
      <figure v-if="wifi" class="kiosk-qr" data-testid="wifi-screen">
        <img :src="wifi.qr" :alt="t('kiosk.wifi_qr')" />
        <figcaption>
          {{
            wifi.auth === "voucher"
              ? t("kiosk.wifi_voucher", { ssid: wifi.ssid, code: wifi.password })
              : t("kiosk.wifi_credentials", { ssid: wifi.ssid, password: wifi.password })
          }}
        </figcaption>
      </figure>
      <a
        v-if="store.result?.label_url"
        class="kiosk-choice"
        :href="store.result.label_url"
        target="_blank"
        rel="noopener"
        data-testid="print-label"
        >{{ t("kiosk.print_label") }}</a
      >
      <!-- eslint-disable-next-line vue/no-v-html -->
      <p v-if="farewellHtml" class="kiosk-farewell kiosk-rich" data-testid="farewell" v-html="farewellHtml" />
      <p v-else class="kiosk-farewell" data-testid="farewell">{{ farewell }}</p>
    </div>
    <!-- Pré-annoncé (RGPD-03) : mention et « Confidentialité » dans le pied de carte, toujours visibles au-dessus de
         « Terminer » ; le sans-rendez-vous a lu le texte à l'identité. -->
    <PrivacyPanel v-if="store.action === 'announced'" @open="privacyToggled" @close="privacyToggled" />
    <button
      type="button"
      class="kiosk-choice kiosk-choice--primary kiosk-summary__finish"
      data-testid="summary-finish"
      @click="finish"
    >
      {{ t("kiosk.finish") }}
    </button>
  </KioskFrame>
</template>
