<script setup lang="ts">
import { onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import RichTranslationsField from "@/app/components/rich_text/RichTranslationsField.vue";
import { languageName } from "@/lib/i18n";
import type { BadgeMode, TenantSettings } from "@/app/types";
import { AA, contrastRatio, formatRatio, HEX, onColor } from "@/lib/contrast";
import KioskThemePreview from "@/app/components/KioskThemePreview.vue";
import { useSessionStore } from "@/app/stores/session";
import LoadFailed from "@/components/LoadFailed.vue";
// Paramètres de l'entité (ADM-01) : nom affiché et couleurs de l'entité (ADM-06, KIO-01 : bienvenue du kiosque, lien
// visiteur ; refonte visuelle 27/11, point 23), langues proposées, langue par défaut, texte de confidentialité ; double
// authentification obligatoire des comptes du back-office (SECU-03, 2FA tous comptes, ajout Axionyx 27/11).
const { t, locale: uiLocale } = useI18n();
const tenant = ref<TenantSettings | null>(null);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const saved = ref(false);
// V2-13 (Axionyx 02/12, décision A9 : « Exhaust » = Exos) : badges des visiteurs, réglage d'entité.
const BADGE_MODES: BadgeMode[] = ["none", "number", "exos"];
// Couleur principale seulement : depuis ADR-0027 (étape 3), le kiosque et le lien visiteur n'emploient que celle-là
// (l'accent suit la principale, public.css) ; l'accent existant est gardé tel quel.
const COLOR_KEYS = ["primary"] as const;
// Couleur du produit montrée tant que l'entité n'a pas la sienne (SiteTenant::DEFAULT_PRIMARY) ; jamais un #000000 trompeur.
const PRODUCT_PRIMARY = "#1f4e79";
function shownColor(key: (typeof COLOR_KEYS)[number]): string {
  return tenant.value?.colors[key] || PRODUCT_PRIMARY;
}
function contrast(hex: string): number | null {
  return HEX.test(hex) ? contrastRatio(hex, onColor(hex)) : null;
}
// Rapport et minimum écrits selon la langue (« 5,43:1 (au moins 4,5:1) » en français).
function contrastParams(hex: string): { ratio: string; minimum: string } {
  return { ratio: formatRatio(contrast(hex) ?? 0, uiLocale.value), minimum: formatRatio(AA, uiLocale.value) };
}
function inkKey(hex: string): string {
  return onColor(hex) === "#FFFFFF"
    ? "app.admin.kiosk_preview.ink_white"
    : "app.admin.kiosk_preview.ink_black";
}
function setColor(key: (typeof COLOR_KEYS)[number], value: string) {
  if (tenant.value) tenant.value.colors = { ...tenant.value.colors, [key]: value };
}
function clearColor(key: (typeof COLOR_KEYS)[number]) {
  if (!tenant.value) return;
  const rest = { ...tenant.value.colors };
  delete rest[key];
  tenant.value.colors = rest;
}
async function load() {
  try {
    tenant.value = (await api<{ tenant: TenantSettings }>("/app/admin/tenant")).tenant;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
async function save() {
  if (!tenant.value) return;
  error.value = null;
  saved.value = false;
  try {
    const {
      name,
      colors,
      locales,
      default_locale,
      privacy_doc,
      intranet_visitor_names,
      photo_enabled,
      contractor_company_stats,
      two_factor_required,
      employee_presence_enabled,
      internal_install,
      policy_presign,
      wallet_pass,
      include_purpose,
      badge_mode,
    } = tenant.value;
    const response = await api<{ tenant: TenantSettings; enroll_required?: boolean; location?: string }>(
      "/app/admin/tenant",
      {
        method: "PATCH",
        body: JSON.stringify({
          tenant: {
            name,
            // Une couleur retirée part vide : le serveur l'efface (compact_blank) au lieu de garder l'ancienne.
            colors: { ...colors, ...Object.fromEntries(COLOR_KEYS.map((key) => [key, colors[key] ?? ""])) },
            locales,
            default_locale,
            // Éditeur riche (V2 point 15) : le serveur tire le texte brut du document.
            privacy_doc: privacy_doc ?? {},
            intranet_visitor_names,
            photo_enabled,
            contractor_company_stats,
            two_factor_required,
            employee_presence_enabled,
            internal_install,
            policy_presign,
            wallet_pass,
            include_purpose,
            badge_mode,
          },
        }),
      },
    );
    // Double authentification exigée par un administrateur non enrôlé : sa session est fermée par
    // le serveur, l'enrôlement imposé l'attend tout de suite.
    if (response.enroll_required && response.location) {
      window.location.assign(response.location);
      return;
    }
    tenant.value = response.tenant;
    // La barre du haut lit le nom dans la session : il change aussitôt (relecture d'Axionyx du 28/11 : l'ancien nom restait
    // affiché jusqu'au rechargement après le renommage).
    const session = useSessionStore();
    if (session.context && tenant.value)
      session.context.tenant = { ...session.context.tenant, name: tenant.value.name };
    // Les écrans du badge (« Sur site », site, intégrations) suivent aussitôt le réglage.
    if (session.context && tenant.value) session.context.badge_mode = tenant.value.badge_mode;
    saved.value = true;
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="tenant-settings">
    <h1>{{ t("app.admin.tenant") }}</h1>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <form v-if="tenant" class="form" @submit.prevent="save">
      <div class="field">
        <label for="tenant-name">{{ t("app.admin.tenant_name") }}</label>
        <input id="tenant-name" v-model="tenant.name" name="name" required maxlength="120" />
        <p class="muted">{{ t("app.admin.tenant_name_hint") }}</p>
      </div>
      <fieldset data-testid="tenant-colors">
        <legend>{{ t("app.admin.tenant_colors") }}</legend>
        <p class="muted">{{ t("app.admin.tenant_colors_hint") }}</p>
        <div v-for="key in COLOR_KEYS" :key="key" class="field">
          <label :for="`tenant-color-${key}`">{{ t(`app.admin.color_${key}`) }}</label>
          <input
            :id="`tenant-color-${key}`"
            :value="shownColor(key)"
            type="color"
            @input="setColor(key, ($event.target as HTMLInputElement).value)"
          />
          <span v-if="!tenant.colors[key]" class="muted" :data-testid="`tenant-default-${key}`">
            {{ t("app.admin.tenant_color_default") }}
          </span>
          <button
            v-else
            type="button"
            class="button button--small button--ghost"
            :data-testid="`tenant-clear-${key}`"
            @click="clearColor(key)"
          >
            {{ t("app.remove") }}
          </button>
          <span
            v-if="tenant.colors[key] && contrast(shownColor(key)) !== null"
            class="muted"
            :data-testid="`tenant-contrast-${key}`"
          >
            {{
              (contrast(shownColor(key)) ?? 0) >= AA
                ? t(inkKey(shownColor(key)), contrastParams(shownColor(key)))
                : t("app.admin.kiosk_preview.too_low", contrastParams(shownColor(key)))
            }}
          </span>
        </div>
        <KioskThemePreview
          :tenant-name="tenant.name"
          :primary="shownColor('primary')"
          :welcome="null"
          :locales="tenant.locales"
        />
      </fieldset>
      <fieldset>
        <legend>{{ t("app.admin.locales") }}</legend>
        <label v-for="locale in tenant.supported_locales" :key="locale" class="check">
          <input v-model="tenant.locales" type="checkbox" :value="locale" />
          {{ languageName(locale) }}
        </label>
      </fieldset>
      <div class="field">
        <label for="default-locale">{{ t("app.admin.default_locale") }}</label>
        <select id="default-locale" v-model="tenant.default_locale">
          <option v-for="locale in tenant.locales" :key="locale" :value="locale">
            {{ languageName(locale) }}
          </option>
        </select>
      </div>
      <RichTranslationsField
        :model-value="tenant.privacy_doc ?? {}"
        name="privacy_text"
        :label="t('app.admin.privacy_text')"
        :locales="tenant.locales"
        profile="long"
        context="privacy"
        @update:model-value="tenant.privacy_doc = $event"
      />
      <label class="check">
        <input v-model="tenant.intranet_visitor_names" type="checkbox" name="intranet_visitor_names" />
        {{ t("app.admin.intranet_visitor_names") }}
      </label>
      <label class="check">
        <input v-model="tenant.photo_enabled" type="checkbox" name="photo_enabled" />
        {{ t("app.admin.photo_enabled") }}
      </label>
      <label class="check">
        <input v-model="tenant.contractor_company_stats" type="checkbox" name="contractor_company_stats" />
        {{ t("app.admin.contractor_company_stats") }}
      </label>
      <!-- V2-1 (décision Q1) : pointage des employés au back-office seulement, coupé par défaut. -->
      <label class="check">
        <input v-model="tenant.employee_presence_enabled" type="checkbox" name="employee_presence_enabled" />
        {{ t("app.admin.employee_presence_enabled") }}
      </label>
      <fieldset data-testid="external-links">
        <legend>{{ t("app.admin.external_links") }}</legend>
        <label class="check">
          <input v-model="tenant.internal_install" type="checkbox" name="internal_install" />
          {{ t("app.admin.internal_install") }}
        </label>
        <p class="muted">{{ t("app.admin.internal_install_help") }}</p>
        <label class="check">
          <input
            v-model="tenant.policy_presign"
            type="checkbox"
            name="policy_presign"
            :disabled="tenant.internal_install"
          />
          {{ t("app.admin.policy_presign") }}
        </label>
        <label class="check">
          <input
            v-model="tenant.wallet_pass"
            type="checkbox"
            name="wallet_pass"
            :disabled="tenant.internal_install"
          />
          {{ t("app.admin.wallet_pass") }}
        </label>
        <p v-if="!tenant.wallet_available" class="muted" data-testid="wallet-unavailable">
          {{ t("app.admin.wallet_pass_unavailable") }}
        </p>
        <p v-if="tenant.internal_install" class="muted" data-testid="internal-install-note">
          {{ t("app.admin.internal_install_overrides") }}
        </p>
      </fieldset>
      <label class="check">
        <input v-model="tenant.include_purpose" type="checkbox" name="include_purpose" />
        {{ t("app.admin.include_purpose") }}
      </label>
      <fieldset data-testid="tenant-badge-mode">
        <legend>{{ t("app.admin.badge_mode") }}</legend>
        <label v-for="mode in BADGE_MODES" :key="mode" class="check">
          <input v-model="tenant.badge_mode" type="radio" name="badge_mode" :value="mode" />
          {{ t(`app.admin.badge_modes.${mode}`) }}
        </label>
        <p class="muted">{{ t("app.admin.badge_mode_hint") }}</p>
      </fieldset>
      <fieldset>
        <legend>{{ t("app.admin.two_factor") }}</legend>
        <label class="check">
          <input v-model="tenant.two_factor_required" type="checkbox" name="two_factor_required" />
          {{ t("app.admin.two_factor_required") }}
        </label>
        <p class="muted" data-testid="two-factor-sso">{{ t("app.admin.two_factor_sso") }}</p>
      </fieldset>
      <button type="submit" class="button">{{ t("app.save") }}</button>
      <!-- Retour à côté du bouton (il était en haut du formulaire, hors de vue). -->
      <p v-if="saved" role="status" class="flash flash--notice">{{ t("app.saved") }}</p>
      <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    </form>
  </section>
</template>
