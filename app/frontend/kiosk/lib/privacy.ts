import { computed } from "vue";
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
// Texte de confidentialité (RGPD-03) de l'entité de la visite (store.tenant : l'entité choisie, celle où la visite est
// cherchée), dans la langue du visiteur, sinon la langue par défaut de l'entité, sinon le texte par défaut. Partagé par
// l'écran d'identité (sans rendez-vous) et le récapitulatif (pré-annoncé, contrôle qualité du 28/11).
export function usePrivacyText() {
  const { t } = useI18n();
  const store = useKioskStore();
  return computed(() => {
    const tenant = store.tenant;
    const own =
      tenant?.privacy?.[store.locale] ?? (tenant ? tenant.privacy?.[tenant.default_locale] : undefined);
    return own?.trim() ? own : t("kiosk.privacy_default", { tenant: tenant?.name ?? "" });
  });
}

// Contenu riche (V2 point 15) : le même texte en HTML, produit et assaini par NOTRE rendu serveur
// (RichText::HtmlRenderer, classes seulement ; KioskApp::HomeController, privacy_html). Seule source d'un v-html de la
// confidentialité : jamais un texte saisi. null : texte par défaut du produit, affiché comme texte (usePrivacyText).
export function usePrivacyHtml() {
  const store = useKioskStore();
  return computed(() => {
    const tenant = store.tenant;
    if (!tenant) return null;
    return tenant.privacy_html?.[store.locale] ?? tenant.privacy_html?.[tenant.default_locale] ?? null;
  });
}
