<script setup lang="ts">
import { variantVars } from "@/kiosk/appearance";
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { fitScheduled, fitSettled } from "@/kiosk/layout/fit_gate";
import { useI18n } from "vue-i18n";
import { formatTimeInZone } from "@/lib/datetime";
import LogoImage from "@/kiosk/layout/LogoImage.vue";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import LanguageSwitch from "@/kiosk/components/LanguageSwitch.vue";
import PrivacyNotice from "@/kiosk/components/PrivacyNotice.vue";
import {
  arrange,
  blockText,
  layoutVars,
  type LayoutBlock,
  type LayoutDocument,
  type ZoneName,
} from "@/kiosk/layout/layout";
import { useOrientation } from "@/kiosk/layout/orientation";
import { SUPPORTED_LOCALES } from "@/lib/i18n";
import { tr } from "@/kiosk/lib/translate";
import { entityColor, onColor } from "@/lib/contrast";
import { revealOnFocus } from "@/kiosk/lib/reveal_field";
// Cadre commun des écrans du kiosque : thème de l'entité (ADM-06), titre, langue (KIO-02), retour,
// consigne en mode dégradé (KIO-15). Tout toucher prolonge la session (KIO-08).
// backLabel : libellé du lien de retour quand « Retour » ne dit pas ce qu'il fait (accueil d'un site partagé :
// « Changer d'entreprise »).
// layout : mise en page publiée (part « appearance ») de l'accueil, rendue par gabarit et zones (V2-17 F) ; absente,
// l'écran garde exactement son rendu d'avant (aucune régression pour les autres écrans ni pour une entité sans version).
const props = defineProps<{
  title: string;
  // Titre mis en forme (V2 point 15, accueil du site) : HTML de notre rendu serveur assaini, mis en ligne (inlineRich).
  titleHtml?: string | null;
  back?: boolean;
  backLabel?: string;
  layout?: LayoutDocument | null;
}>();
const emit = defineEmits<{ (e: "back"): void }>();
const { locale, t } = useI18n();
const store = useKioskStore();
const locales = computed(() => store.tenant?.locales ?? SUPPORTED_LOCALES);
// V2-4 : salutation en tête des écrans du parcours. Visiteur identifié : rendue par le serveur ; sans rendez-vous : composée
// ici avec sa propre saisie, une fois l'arrivée enregistrée (le serveur ne lui renvoie jamais ce qu'il a tapé, KIO-09).
// Civilité seulement si choisie (jamais devinée) : « Bonjour Madame Roux », sinon « Bonjour Léa Roux ».
const greeting = computed(() => {
  if (store.greetingHello) return store.greetingHello;
  // « Déjà venu·e » dont le jeton a été retiré (identité d'une autre personne) : comme sans rendez-vous, le nom tapé (E-1).
  if ((store.action !== "unannounced" && store.action !== "returning") || !store.result) return null;
  // Saisie propre de la personne : jamais une valeur préremplie d'une autre fiche laissée telle quelle (revue N5/N6).
  const own = store.ownValues;
  const pick = (key: string) => (typeof own[key] === "string" ? (own[key] as string).trim() : "");
  const salutation = pick("salutation");
  const name =
    ["ms", "mr"].includes(salutation) && pick("last_name")
      ? `${t(`kiosk.salutations.${salutation}`)} ${pick("last_name")}`
      : [pick("first_name"), pick("last_name")].filter(Boolean).join(" ");
  return name ? t("kiosk.greeting.hello", { name }) : null;
});
// Entrée de la tablette (ADM-16), dans la langue choisie, sinon en français.
const entranceName = computed(() => {
  const names = store.context?.site.entrance;
  return names ? (names[store.locale] ?? names.fr ?? null) : null;
});
const orientation = useOrientation();
const arranged = computed(() => arrange(props.layout, orientation.value));
const ZONES: ZoneName[] = ["aside", "main", "footer"];
// Toutes les zones sont rendues ; une zone vide est masquée (ui.css), sauf quand le Studio dispose les blocs sur la
// tablette simulée (glisser-déposer, point 17) : elle sert alors de cible de dépôt.
const zones = computed(() => (arranged.value ? ZONES : []));
const isEmpty = (zone: ZoneName) => (arranged.value?.zones[zone].length ?? 0) === 0;
const zoneGroups = computed(() => ({
  stage: zones.value.filter((zone) => zone !== "footer"),
  foot: zones.value.filter((zone) => zone === "footer"),
}));
const hasTitle = computed(
  () => !!arranged.value && ZONES.some((z) => arranged.value!.zones[z].some((b) => b.kind === "title")),
);
// Titre de l'accueil (V2 point 15 ; correction d'Axionyx, patch STUDIO_TEXTES_WIP 95668f61) : le texte d'accueil
// du SITE quand il est saisi ; le bloc « Titre » de la mise en page n'en porte qu'une copie prise à sa création
// (KioskLayoutDocument.from_theme), qui masquait toute modification ultérieure de l'accueil. Sans texte du site : le
// texte du bloc, sinon le titre de l'écran.
const siteWelcome = computed(() => tr(store.theme?.texts.welcome, store.locale, ""));
// Bloc « Texte » riche : SEULE source de son v-html, le HTML kiosk_html du serveur (appearance.html, assaini, aucun
// lien : le kiosque ne quitte jamais l'application) ; langue de la tablette, sinon le français, sinon texte brut.
function blockHtml(block: { id: string }, lang: string): string | null {
  const html = store.tenant?.appearance?.html?.[block.id];
  return html?.[lang] || html?.fr || null;
}
function titleText(block: LayoutBlock) {
  return siteWelcome.value || blockText(block, store.locale, props.title);
}
function blockClasses(block: LayoutBlock) {
  return [
    `kiosk-block--${block.kind}`,
    block.props.align ? `kiosk-block--align-${block.props.align}` : null,
    block.props.size ? `kiosk-block--size-${block.props.size}` : null,
    block.props.emphasis === "strong" ? "kiosk-block--strong" : null,
  ];
}
// Bloc « heure » : heure du SITE (jamais celle du poste), à la minute.
const now = ref(Date.now());
let clockTimer: ReturnType<typeof setInterval> | undefined;
const clock = computed(() =>
  formatTimeInZone(
    new Date(now.value).toISOString(),
    store.locale,
    store.context?.site.time_zone || "Europe/Zurich",
  ),
);
const style = computed(() => {
  const colors = store.theme?.colors ?? store.tenant?.colors ?? {};
  const background = store.theme?.assets.background;
  const primary = entityColor(colors.primary);
  return {
    "--primary": primary,
    "--on-primary": onColor(primary),
    ...(background ? { "--kiosk-background": `url("${background}")` } : {}),
    ...variantVars(store.tenant?.appearance, primary),
    ...(arranged.value ? layoutVars(props.layout) : {}),
  };
});
// Chaque écran, et chaque nouvel état d'un écran (titre qui change : « Confirmez votre départ »), s'ouvre en haut
// : sinon il gardait le défilement de l'écran précédent et le haut du logo restait sous le bandeau.
const card = ref<HTMLElement | null>(null);
// Carte du mode gabarit : posée dans une boucle (v-for), donc par fonction de ref (une seule carte d'actions).
function setCard(el: unknown) {
  card.value = (el as HTMLElement | null) ?? null;
}
function toTop() {
  (document.scrollingElement ?? document.documentElement).scrollTop = 0;
  if (card.value) card.value.scrollTop = 0;
}
// Clavier virtuel ouvert : iPadOS réduit la fenêtre visible (visualViewport) sans réduire la
// page ; le clavier couvrait alors la 1re ligne de résultat. Tant qu'il est ouvert, l'écran se resserre en haut (cadre
// de lecture du QR masqué, carte collée en haut) : champ et 1re ligne restent au-dessus du clavier.
const keyboard = ref(false);
function onViewport() {
  const viewport = window.visualViewport;
  // Zoom par pincement (permis, WCAG 1.4.4) : la fenêtre visible rétrécit aussi, mais avec une échelle > 1.
  keyboard.value = !!viewport && viewport.scale <= 1.01 && viewport.height < window.innerHeight - 120;
}
// Point 17 (geste final du 08/12 : « Centré » paysage, 5e bouton coupé et « Changer d'entreprise » hors écran) : l'accueil
// en gabarit a la hauteur de l'écran ; s'il ne tient pas (nombre de choix, longueur des textes, langue, orientation),
// il se resserre d'un cran (data-density 1, puis 2 : choix, marges, titre, logo ; ui.css), jamais au-delà des cibles de
// 44 px. Mesuré à chaque changement de contenu ou de taille, sur la tablette comme dans le jumeau (même composant).
const screenEl = ref<HTMLElement | null>(null);
const DENSITIES = ["0", "1", "2"];
// Mot du titre plus large que sa colonne (r3) : il serait coupé ; l'écran se resserre d'abord (police mesurée au canevas).
let measureCanvas: HTMLCanvasElement | undefined;
// Largeur du mot le plus large du titre, à sa police calculée (0 si rien à mesurer).
function widestWord(el: HTMLElement): number {
  const ctx = (measureCanvas ??= document.createElement("canvas")).getContext?.("2d");
  if (!ctx || !el.clientWidth) return 0;
  const style = getComputedStyle(el);
  ctx.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
  const spacing = parseFloat(style.letterSpacing) || 0;
  return Math.max(
    0,
    ...(el.textContent ?? "").split(/\s+/).map((word) => ctx.measureText(word).width + spacing * word.length),
  );
}
// Largeur disponible pour le titre : celle de sa COLONNE (zone, sans ses marges intérieures), jamais la boîte du titre
// seule : dans la zone (flex), un mot insécable élargit le titre à sa propre largeur (min-content) et la boîte du titre
// paraît alors assez large (cause du rouge du geste du 08/12 08h02, densité restée à 0, mot débordant des deux côtés).
function columnWidth(el: HTMLElement): number {
  const zone = el.closest<HTMLElement>(".kiosk-zone");
  if (!zone) return el.clientWidth;
  const style = getComputedStyle(zone);
  const inner =
    zone.clientWidth - (parseFloat(style.paddingLeft) || 0) - (parseFloat(style.paddingRight) || 0);
  return Math.min(el.clientWidth, inner);
}
function wordTooWide(el: HTMLElement): boolean {
  return widestWord(el) > columnWidth(el) + 1;
}
// r3 bis (geste relecture2 08/12 08h02, « Besucheranmeldungsterminal ») : densité 2 atteinte et un mot du titre encore
// plus large que sa colonne : la police de CE titre est réduite à la juste taille, jamais sous TITLE_FLOOR_PX (lisible) ;
// au plancher, le mot est coupé avec trait d'union (hyphens, dictionnaire du moteur : Safari de l'iPad l'a pour FR/DE/EN),
// sinon au bord de la colonne en dernier recours (classe kiosk-title--cut). Jamais un mot hors de l'écran.
const TITLE_FLOOR_PX = 20;
function fitTitles(root: HTMLElement) {
  root.querySelectorAll<HTMLElement>(".kiosk-zone h1").forEach((el) => {
    el.style.removeProperty("font-size");
    el.classList.remove("kiosk-title--cut");
    const widest = widestWord(el);
    const width = columnWidth(el);
    if (widest <= width + 1) return;
    const size = parseFloat(getComputedStyle(el).fontSize);
    const fitted = Math.floor(((size * (width - 2)) / widest) * 10) / 10;
    el.style.setProperty("font-size", `${Math.max(TITLE_FLOOR_PX, fitted)}px`);
    if (wordTooWide(el)) el.classList.add("kiosk-title--cut");
  });
}
function overflows(root: HTMLElement): boolean {
  if (root.scrollHeight > root.clientHeight + 1) return true;
  if ([...root.querySelectorAll<HTMLElement>(".kiosk-zone h1")].some(wordTooWide)) return true;
  return [...root.querySelectorAll<HTMLElement>(".kiosk-stage, .kiosk-zone")].some(
    (el) => getComputedStyle(el).display !== "contents" && el.scrollHeight > el.clientHeight + 1,
  );
}
function fit() {
  const root = screenEl.value;
  if (!root || !arranged.value) return;
  root.querySelectorAll<HTMLElement>(".kiosk-zone h1").forEach((el) => {
    el.style.removeProperty("font-size"); // police du titre de la feuille (densité) avant toute mesure
    el.classList.remove("kiosk-title--cut");
  });
  for (const density of DENSITIES) {
    root.dataset.density = density; // lecture de mise en page aussitôt (synchrone), sans rendu intermédiaire
    if (!overflows(root)) return;
  }
  fitTitles(root);
}
let fitFrame = 0;
let fitTimer = 0;
// WebKit ne donne aucune image à un cadre hors de la vue (tablette simulée du Studio défilée, écart de la démo e33b6b0e) :
// le resserrement passe aussi par un délai court ; la mesure des garde-fous l'applique d'abord s'il attend (fit_gate.ts).
const FIT_FALLBACK_MS = 20;
function runFit() {
  cancelAnimationFrame(fitFrame);
  window.clearTimeout(fitTimer);
  fitSettled(runFit);
  fit();
}
function scheduleFit() {
  cancelAnimationFrame(fitFrame);
  window.clearTimeout(fitTimer);
  fitFrame = requestAnimationFrame(runFit);
  fitTimer = window.setTimeout(runFit, FIT_FALLBACK_MS);
  fitScheduled(runFit); // la mesure des garde-fous l'appliquera d'abord s'il attend encore (kd-m1)
}
let resizeObserver: ResizeObserver | undefined;
let mutationObserver: MutationObserver | undefined;
watch([arranged, () => store.locale], () => void nextTick(scheduleFit));
onMounted(() => {
  toTop();
  if (screenEl.value && typeof ResizeObserver !== "undefined") {
    resizeObserver = new ResizeObserver(scheduleFit);
    resizeObserver.observe(screenEl.value);
    // Choix ajoutés, retirés, masqués ou montrés (v-show, hidden : attributs style et hidden), textes changés. Jamais
    // data-density (posé ici) ; jamais le bloc que l'on fait glisser dans le Studio (son translate ne change pas l'écran).
    mutationObserver = new MutationObserver((records) => {
      // Ni le bloc glissé, ni la police ou la classe d'un titre posées par fitTitles (sinon l'ajustement se relancerait).
      const ignored = records.every(
        (r) =>
          r.type === "attributes" &&
          ((r.target as Element).closest?.(".kiosk-block--dragging") ||
            (r.target as Element).matches?.(".kiosk-zone h1")),
      );
      if (!ignored) scheduleFit();
    });
    mutationObserver.observe(screenEl.value, {
      childList: true,
      subtree: true,
      characterData: true,
      attributes: true,
      // r3 bis : data-template (gabarit d'une version publiée appliquée sans rechargement : autres largeurs de colonne).
      attributeFilter: ["style", "hidden", "class", "data-template"],
    });
    // Police du kiosque arrivée après la première mesure (font-display: swap) : autres largeurs de mots.
    document.fonts?.addEventListener?.("loadingdone", scheduleFit);
    // Mise en page du Studio (point 17) : la classe de body montre les zones vides comme cibles, sans changer l'écran.
    mutationObserver.observe(document.body, { attributes: true, attributeFilter: ["class"] });
  }
  scheduleFit();
  clockTimer = setInterval(() => (now.value = Date.now()), 30000);
  window.visualViewport?.addEventListener("resize", onViewport);
  onViewport();
});
onBeforeUnmount(() => {
  resizeObserver?.disconnect();
  mutationObserver?.disconnect();
  document.fonts?.removeEventListener?.("loadingdone", scheduleFit);
  cancelAnimationFrame(fitFrame);
  window.clearTimeout(fitTimer);
  fitSettled(runFit);
  window.visualViewport?.removeEventListener("resize", onViewport);
  if (clockTimer) clearInterval(clockTimer);
});
watch(() => props.title, toTop, { flush: "post" });
function setLocale(value: string) {
  store.setLocale(value);
  locale.value = value;
}
</script>
<template>
  <section
    ref="screenEl"
    class="kiosk-screen"
    :class="{
      'kiosk-screen--background': store.theme?.assets.background,
      'kiosk-screen--keyboard': keyboard,
      'kiosk-screen--variants': store.tenant?.appearance,
      'kiosk-screen--layout': arranged,
    }"
    :data-template="arranged?.template"
    :style="style"
    data-testid="kiosk-screen"
    :data-screen="store.screen"
    @pointerdown="store.touch()"
    @keydown="store.touch()"
    @focusin="revealOnFocus"
  >
    <template v-if="arranged">
      <h1 v-if="!hasTitle" class="visually-hidden" data-testid="welcome">{{ title }}</h1>
      <!-- Scène (colonne/bandeau + carte) : regroupée seulement pour « centré » (colonne centrée de la maquette) ;
           display: contents ailleurs, les zones restent placées par la grille de l'écran. -->
      <div class="kiosk-stage">
        <div
          v-for="zone in zoneGroups.stage"
          :key="zone"
          class="kiosk-zone"
          :class="[`kiosk-zone--${zone}`, { 'kiosk-zone--empty': isEmpty(zone) }]"
          :data-zone="zone"
        >
          <div
            v-for="block in arranged.zones[zone]"
            :key="block.id"
            class="kiosk-block"
            :class="blockClasses(block)"
            :data-block="block.kind"
            :data-block-id="block.id"
          >
            <template v-if="block.kind === 'logo'">
              <LogoImage
                :logo="store.theme?.assets.logo"
                :logo-alt="store.theme?.assets.logo_alt"
                :alt="t('kiosk.logo_alt', { name: store.tenant?.name ?? '' })"
                :context="`${arranged.template}|${zone}|${style['--primary']}`"
              />
              <p v-if="store.tenant" class="kiosk-screen__tenant" data-testid="tenant-name">
                {{ store.tenant.name }}
              </p>
            </template>
            <!-- eslint-disable vue/no-v-html -->
            <h1 v-else-if="block.kind === 'title' && titleHtml" data-testid="welcome" v-html="titleHtml" />
            <!-- eslint-enable vue/no-v-html -->
            <h1 v-else-if="block.kind === 'title'" data-testid="welcome">
              {{ titleText(block) }}
            </h1>
            <!-- eslint-disable vue/no-v-html -->
            <div
              v-else-if="block.kind === 'text' && blockHtml(block, store.locale)"
              class="kiosk-block__text kiosk-rich"
              v-html="blockHtml(block, store.locale)"
            />
            <!-- eslint-enable vue/no-v-html -->
            <p v-else-if="block.kind === 'text'" class="kiosk-block__text">
              {{ blockText(block, store.locale) }}
            </p>
            <img
              v-else-if="
                block.kind === 'image' &&
                store.theme?.assets[block.props.asset === 'logo' ? 'logo' : 'background']
              "
              :src="store.theme?.assets[block.props.asset === 'logo' ? 'logo' : 'background']"
              alt=""
              class="kiosk-block__image"
            />
            <div v-else-if="block.kind === 'actions'" :ref="setCard" class="kiosk-choices">
              <p v-if="store.errors._base" role="alert" class="kiosk-error" data-testid="kiosk-base-error">
                {{
                  store.errors._base === "already_present"
                    ? t("kiosk.already_present")
                    : t("kiosk.base_error")
                }}
              </p>
              <slot />
              <button v-if="back" type="button" class="link" data-testid="back" @click="emit('back')">
                {{ backLabel ?? t("common.back") }}
              </button>
            </div>
            <LanguageSwitch
              v-else-if="block.kind === 'language'"
              :locales="locales"
              :model-value="store.locale"
              @update:model-value="setLocale"
            />
            <PrivacyNotice v-else-if="block.kind === 'privacy_link'" />
            <p v-else-if="block.kind === 'site_name'" class="kiosk-site" data-testid="site-name">
              {{ store.context?.site.name }}<template v-if="entranceName"> — {{ entranceName }}</template>
            </p>
            <p v-else-if="block.kind === 'clock'" class="kiosk-block__clock">
              <time>{{ clock }}</time>
            </p>
          </div>
        </div>
      </div>
      <div
        v-for="zone in zoneGroups.foot"
        :key="zone"
        class="kiosk-zone"
        :class="[`kiosk-zone--${zone}`, { 'kiosk-zone--empty': isEmpty(zone) }]"
        :data-zone="zone"
      >
        <div
          v-for="block in arranged.zones[zone]"
          :key="block.id"
          class="kiosk-block"
          :class="blockClasses(block)"
          :data-block="block.kind"
          :data-block-id="block.id"
        >
          <template v-if="block.kind === 'logo'">
            <img
              v-if="store.theme?.assets.logo"
              :src="store.theme.assets.logo"
              :alt="t('kiosk.logo_alt', { name: store.tenant?.name ?? '' })"
              class="kiosk-logo"
              data-testid="logo"
            />
            <p v-if="store.tenant" class="kiosk-screen__tenant" data-testid="tenant-name">
              {{ store.tenant.name }}
            </p>
          </template>
          <!-- eslint-disable vue/no-v-html -->
          <h1 v-else-if="block.kind === 'title' && titleHtml" data-testid="welcome" v-html="titleHtml" />
          <!-- eslint-enable vue/no-v-html -->
          <h1 v-else-if="block.kind === 'title'" data-testid="welcome">
            {{ titleText(block) }}
          </h1>
          <!-- eslint-disable vue/no-v-html -->
          <div
            v-else-if="block.kind === 'text' && blockHtml(block, store.locale)"
            class="kiosk-block__text kiosk-rich"
            v-html="blockHtml(block, store.locale)"
          />
          <!-- eslint-enable vue/no-v-html -->
          <p v-else-if="block.kind === 'text'" class="kiosk-block__text">
            {{ blockText(block, store.locale) }}
          </p>
          <img
            v-else-if="
              block.kind === 'image' &&
              store.theme?.assets[block.props.asset === 'logo' ? 'logo' : 'background']
            "
            :src="store.theme?.assets[block.props.asset === 'logo' ? 'logo' : 'background']"
            alt=""
            class="kiosk-block__image"
          />
          <div v-else-if="block.kind === 'actions'" :ref="setCard" class="kiosk-choices">
            <p v-if="store.errors._base" role="alert" class="kiosk-error" data-testid="kiosk-base-error">
              {{
                store.errors._base === "already_present" ? t("kiosk.already_present") : t("kiosk.base_error")
              }}
            </p>
            <slot />
            <button v-if="back" type="button" class="link" data-testid="back" @click="emit('back')">
              {{ backLabel ?? t("common.back") }}
            </button>
          </div>
          <LanguageSwitch
            v-else-if="block.kind === 'language'"
            :locales="locales"
            :model-value="store.locale"
            @update:model-value="setLocale"
          />
          <PrivacyNotice v-else-if="block.kind === 'privacy_link'" />
          <p v-else-if="block.kind === 'site_name'" class="kiosk-site" data-testid="site-name">
            {{ store.context?.site.name }}<template v-if="entranceName"> — {{ entranceName }}</template>
          </p>
          <p v-else-if="block.kind === 'clock'" class="kiosk-block__clock">
            <time>{{ clock }}</time>
          </p>
        </div>
      </div>
    </template>
    <template v-else>
      <header class="kiosk-screen__header">
        <img
          v-if="store.theme?.assets.logo"
          :src="store.theme.assets.logo"
          :alt="t('kiosk.logo_alt', { name: store.tenant?.name ?? '' })"
          class="kiosk-logo"
          data-testid="logo"
        />
        <!-- eslint-disable vue/no-v-html -->
        <h1 v-if="titleHtml" data-testid="welcome" v-html="titleHtml" />
        <!-- eslint-enable vue/no-v-html -->
        <h1 v-else data-testid="welcome">{{ title }}</h1>
        <!-- V2-4 : salutation du visiteur identifié, en tête de chaque écran de son parcours (« pour être sûr que c'est la
             bonne personne »). -->
        <p v-if="greeting && store.screen !== 'welcome'" class="kiosk-greeting" data-testid="greeting">
          {{ greeting }}
        </p>
        <p v-if="store.tenant" class="kiosk-screen__tenant" data-testid="tenant-name">
          {{ store.tenant.name }}
        </p>
        <LanguageSwitch :locales="locales" :model-value="store.locale" @update:model-value="setLocale" />
      </header>
      <div ref="card" class="kiosk-choices">
        <!-- Refus du serveur sans écran à rouvrir (audit neutre du 26/11 : 422 muet) : toujours un message. -->
        <p v-if="store.errors._base" role="alert" class="kiosk-error" data-testid="kiosk-base-error">
          {{ store.errors._base === "already_present" ? t("kiosk.already_present") : t("kiosk.base_error") }}
        </p>
        <slot />
        <button v-if="back" type="button" class="link" data-testid="back" @click="emit('back')">
          {{ backLabel ?? t("common.back") }}
        </button>
      </div>
      <footer class="kiosk-screen__footer">
        <!-- Hors ligne, seul l'écran Offline s'affiche et porte la consigne (audit neutre du 26/11 : consigne en double). -->
        <p class="kiosk-site">
          {{ store.context?.site.name }}<template v-if="entranceName"> — {{ entranceName }}</template>
        </p>
      </footer>
    </template>
  </section>
</template>
