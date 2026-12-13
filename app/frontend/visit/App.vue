<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import { languageName } from "@/lib/i18n";
import { formatInZone } from "@/lib/datetime";
import SignaturePad from "@/kiosk/components/SignaturePad.vue";
import Icon from "@/components/Icon.vue";
import { entityColor, onColor } from "@/lib/contrast";
import { applyTheme, currentTheme, ensureStoredTheme, watchSystemTheme, type Theme } from "@/lib/theme";
import type { VisitContext } from "@/visit/types";
import Questionnaire from "@/visit/Questionnaire.vue";
import SmsConsent from "@/visit/SmsConsent.vue";

// Page publique du visiteur : résumé minimal de la visite et objet du lien (NOT-04, SECU-09). Lien de signature
// (VIS-05) : règlements à lire jusqu'au bout puis signature au doigt ou à la souris, enregistrée une seule fois.
const props = defineProps<{ context: VisitContext }>();
const { t } = useI18n();
const scheduled = computed(() =>
  formatInZone(props.context.visit.scheduled_at, props.context.locale, props.context.visit.time_zone, "long"),
);
const primary = computed(() => entityColor(props.context.tenant.colors?.primary));
const style = computed(() => ({ "--primary": primary.value, "--on-primary": onColor(primary.value) }));
// Thème clair ou sombre (ADR-0027) : préférence du système, ou choix retenu par la bascule.
// Libellé de la bascule = thème affiché, suivi pendant la session.
ensureStoredTheme();
const theme = ref<Theme>(currentTheme());
onBeforeUnmount(watchSystemTheme((value) => (theme.value = value)));
// Annulé au démontage (11/12, Axionyx 12h11) : aucun effet après avoir quitté l'écran.
let languageTimer = 0;
onBeforeUnmount(() => window.clearTimeout(languageTimer));
function toggleTheme() {
  theme.value = theme.value === "dark" ? "light" : "dark";
  applyTheme(theme.value);
}
// Langue de la page (ADM-13) : celle gardée pour ce visiteur ; un autre choix est gardé (envois suivants) puis la page
// se recharge dans cette langue.
const switching = ref(false);
async function switchLocale(code: string) {
  if (code === props.context.locale || switching.value) return;
  switching.value = true;
  error.value = null;
  try {
    if (props.context.can_change_locale)
      await api(`${window.location.pathname}/locale?locale=${code}`, {
        method: "POST",
        body: JSON.stringify({ locale: code }),
      });
    // Marque « langue gardée » le temps du rechargement seulement (retirée de l'adresse dès l'affichage).
    const saved = props.context.can_change_locale ? "&language_saved=1" : "";
    window.location.assign(`${window.location.pathname}?locale=${encodeURIComponent(code)}${saved}`);
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("common.error"));
    switching.value = false;
  }
}
// Après un choix seulement (jamais au chargement simple) : « Nous vous écrirons désormais en … », dans la nouvelle
// langue, annoncé par une zone aria-live polie déjà présente avant que le texte n'y soit posé.
const languageSaved = ref("");
onMounted(() => {
  const url = new URL(window.location.href);
  if (url.searchParams.get("language_saved") !== "1") return;
  url.searchParams.delete("language_saved");
  window.history.replaceState(window.history.state, "", url.pathname + url.search);
  languageTimer = window.setTimeout(() => (languageSaved.value = t("visit.language_saved")), 100);
});
const signing = computed(() => props.context.purpose === "sign");
// Titre selon ce qui est vraiment demandé (2e contrôle au geste du lot B) : tâches seules quand l'entité coupe la signature
// à l'avance ; accès Wi-Fi seul quand aucun rappel n'est prévu (P5, V2 point 9).
const heading = computed(() => {
  if (signing.value && props.context.presign === false) return t("visit.purpose.tasks");
  if (props.context.purpose === "sms" && props.context.sms && !props.context.sms.reminder)
    return t("visit.purpose.sms_wifi_only");
  return t(`visit.purpose.${props.context.purpose}`);
});
const signature = ref<string | null>(null);
const accepted = ref(false);
const done = ref(false);
const error = ref<string | null>(null);
const busy = ref(false);
const cancelled = ref(false);
// Annulation de sa venue (VIS-08), confirmée par une case à cocher.
const confirmCancel = ref(false);
// Tâches de l'intervenant (VIS-11) : cochées puis confirmées ; le kiosque ne les redemandera pas.
const checkedTasks = ref<string[]>(
  props.context.tasks.filter((task) => task.confirmed).map((task) => task.id),
);
const tasksDone = ref(props.context.tasks.length > 0 && props.context.tasks.every((task) => task.confirmed));
const tasksReady = computed(() =>
  props.context.tasks.every((task) => !task.required || checkedTasks.value.includes(task.id)),
);
async function confirmTasks() {
  busy.value = true;
  error.value = null;
  try {
    await api(`${window.location.pathname}/tasks?locale=${props.context.locale}`, {
      method: "POST",
      body: JSON.stringify({ tasks: checkedTasks.value }),
    });
    tasksDone.value = true;
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("common.error"));
  } finally {
    busy.value = false;
  }
}
async function cancelVisit() {
  busy.value = true;
  error.value = null;
  try {
    await api(`${window.location.pathname}/cancellation?locale=${props.context.locale}`, { method: "POST" });
    cancelled.value = true;
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("common.error"));
  } finally {
    busy.value = false;
  }
}
async function sign() {
  busy.value = true;
  error.value = null;
  try {
    await api(`${window.location.pathname}/signatures?locale=${props.context.locale}`, {
      method: "POST",
      body: JSON.stringify({
        signature: signature.value,
        policies: props.context.policies.map((p) => ({ id: p.id, version: p.version })),
      }),
    });
    done.value = true;
  } catch (e) {
    const fields = (e as { payload?: { fields?: Record<string, string> } }).payload?.fields;
    error.value = fields
      ? Object.values(fields).join(" ")
      : errorMessage(e, t("common.error"), t("common.error"));
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <main class="guest-shell" :style="style">
    <button
      type="button"
      class="guest-theme"
      data-testid="theme-toggle"
      :aria-label="theme === 'dark' ? t('visit.to_light') : t('visit.to_dark')"
      @click="toggleTheme"
    >
      <Icon :name="theme === 'dark' ? 'sun' : 'moon'" />
    </button>
    <h1 data-testid="tenant-name">{{ context.tenant.name }}</h1>
    <nav
      v-if="context.tenant.locales.length > 1"
      class="guest-languages"
      :aria-label="t('visit.language')"
      data-testid="guest-languages"
    >
      <button
        v-for="code in context.tenant.locales"
        :key="code"
        type="button"
        :lang="code"
        :aria-current="code === context.locale ? 'true' : undefined"
        :disabled="switching"
        :data-locale="code"
        @click="switchLocale(code)"
      >
        {{ languageName(code) }}
      </button>
    </nav>
    <p class="guest-language-saved" aria-live="polite" data-testid="language-saved">{{ languageSaved }}</p>
    <h2>{{ heading }}</h2>
    <div class="guest-facts">
      <p>{{ t("visit.when", { date: scheduled }) }}</p>
      <p>{{ t("visit.where", { site: context.visit.site }) }}</p>
      <p>{{ t("visit.host", { host: context.visit.host }) }}</p>
    </div>
    <template v-if="signing">
      <section v-if="context.tasks.length" class="form" data-testid="guest-tasks">
        <h3>{{ t("visit.tasks_title") }}</h3>
        <p v-if="tasksDone" class="flash flash--notice" role="status" data-testid="tasks-done">
          {{ t("visit.tasks_done") }}
        </p>
        <template v-else>
          <label v-for="task in context.tasks" :key="task.id" class="check">
            <input v-model="checkedTasks" type="checkbox" :value="task.id" />
            {{ task.label }}
            <strong v-if="task.required"> ({{ t("kiosk.tasks_required") }})</strong>
          </label>
          <button type="button" class="button" :disabled="!tasksReady || busy" @click="confirmTasks">
            {{ t("kiosk.tasks_confirm") }}
          </button>
        </template>
      </section>
      <p v-if="done" class="flash flash--notice" role="status" data-testid="signed">
        {{ t("visit.signed") }}
      </p>
      <p
        v-else-if="context.policies.length === 0 && context.presign !== false"
        class="muted"
        data-testid="nothing-to-sign"
      >
        {{ t("visit.nothing_to_sign") }}
      </p>
      <form v-else class="form" data-testid="sign-form" @submit.prevent="sign">
        <article v-for="policy in context.policies" :key="policy.id" class="policy">
          <h3 :lang="policy.locale">{{ policy.title }}</h3>
          <p v-if="policy.fallback" class="muted policy-fallback" data-testid="policy-fallback">
            {{ t("visit.policy_fallback", { language: languageName(policy.locale ?? "") }) }}
          </p>
          <!-- HTML produit par SafeMarkdown côté serveur : texte échappé puis liste blanche (plan §4.5). -->
          <!-- eslint-disable-next-line vue/no-v-html -->
          <div :lang="policy.locale" v-html="policy.html" />
        </article>
        <label class="check"><input v-model="accepted" type="checkbox" /> {{ t("visit.accept") }}</label>
        <SignaturePad @change="signature = $event" />
        <p v-if="error" class="flash flash--alert" role="alert">{{ error }}</p>
        <button type="submit" class="button" :disabled="!accepted || !signature || busy">
          {{ t("kiosk.sign_accept") }}
        </button>
      </form>
    </template>
    <Questionnaire
      v-else-if="context.purpose === 'questionnaire' && context.questionnaire"
      :questionnaire="context.questionnaire"
      :locale="context.locale"
    />
    <SmsConsent
      v-else-if="context.purpose === 'sms' && context.sms"
      :sms="context.sms"
      :locale="context.locale"
    />
    <template v-else-if="context.purpose === 'cancel'">
      <p v-if="cancelled" class="flash flash--notice" role="status" data-testid="cancelled">
        {{ t("visit.cancelled") }}
      </p>
      <form v-else class="form" @submit.prevent="cancelVisit">
        <label class="check"
          ><input v-model="confirmCancel" type="checkbox" /> {{ t("visit.confirm_cancel") }}</label
        >
        <p v-if="error" class="flash flash--alert" role="alert">{{ error }}</p>
        <button type="submit" class="button" :disabled="!confirmCancel || busy">
          {{ t("visit.cancel_button") }}
        </button>
      </form>
    </template>
    <p v-else class="muted">{{ t("visit.no_action") }}</p>
  </main>
</template>
