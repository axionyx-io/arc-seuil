<script setup lang="ts">
// Onglet « Textes » du Studio (V2 point 15, contrat du jumeau et de la publication §8, layout « split ») : les textes du SITE que la
// tablette affiche (accueil, au revoir, lieu d'attente, consignes, consigne de badge), dans chaque langue, avec les champs
// riches du point 15 (RichTranslationsField, profil « short », contexte site_text.<clé>). Chaque saisie est montrée
// aussitôt dans la tablette simulée, sur l'écran où le visiteur la lit (twin.show) : HTML du même rendu que la tablette
// (POST /app/admin/rich_text/preview) et texte brut. « Enregistrer » écrit le brouillon par le PATCH du site
// (settings.texts_doc ; le serveur en tire le texte brut) ; rien ne change sur les tablettes avant « Publier… ».
// Mêmes données que la fiche du site : une seule source, aucun texte en double.
import { nextTick, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { ApiError, api } from "@/lib/api";
import { SUPPORTED_LOCALES } from "@/lib/i18n";
import { AA, formatRatio } from "@/lib/contrast";
import RichTranslationsField from "@/app/components/rich_text/RichTranslationsField.vue";
import { isBlank, type RichDoc } from "@/lib/rich_text/schema";
import { refusalLabel } from "@/lib/rich_text/refusal";
import { goToRefusedField } from "@/lib/rich_text/go_to_refused";
import type { TwinHandle } from "@/app/studio/journeys/labels";

const TEXT_KEYS = ["welcome", "farewell", "waiting_area", "instructions", "badge_instructions"] as const;
type TextKey = (typeof TEXT_KEYS)[number];
type Docs = Record<string, RichDoc | null>;
type TextsDoc = Record<TextKey, Docs>;
type Rendered = Record<TextKey, Partial<Record<string, string>>>;

// Écran de la tablette où chaque texte se lit.
const SCREEN: Record<TextKey, string> = {
  welcome: "welcome",
  farewell: "summary",
  waiting_area: "summary",
  instructions: "summary",
  badge_instructions: "summary",
};

const props = defineProps<{ site: string; twin?: TwinHandle }>();
const emit = defineEmits<{ (e: "dirty", value: boolean): void; (e: "saved"): void }>();
const { t, locale } = useI18n();
const locales = SUPPORTED_LOCALES;
const docs = ref<TextsDoc | null>(null);
const dirty = ref(false);
const busy = ref(false);
const message = ref<string | null>(null);
const failure = ref<string | null>(null);
// Refus nommé par le serveur (422, démo 272f0f55, relecture2 17h42) : comme la fiche du site, le message (champ, langue,
// limite) est posé au-dessus de l'éditeur concerné, le champ marqué, amené sous ce qui est collé en haut, curseur au début.
type FieldRefusal = { field: string; locale?: string | null; code?: string; count?: number; max?: number };
const fieldErrors = ref<Partial<Record<TextKey, string>>>({});
function isTextKey(field: string): field is TextKey {
  return (TEXT_KEYS as readonly string[]).includes(field);
}
function refusals(e: unknown): FieldRefusal[] {
  if (!(e instanceof ApiError) || e.status !== 422) return [];
  const payload = e.payload as { fields?: FieldRefusal[] } | null;
  return (payload?.fields ?? []).filter((f) => isTextKey(f.field));
}
function refusalMessage(f: FieldRefusal, details: string[]): string {
  const label = refusalLabel(t(`app.studio.texts.fields.${f.field}`), f.locale);
  const number = new Intl.NumberFormat(locale.value);
  if (f.code === "too_long" && f.count !== undefined && f.max !== undefined)
    return t("app.rich_text.field_too_long", {
      label,
      count: number.format(f.count),
      max: number.format(f.max),
    });
  // Revue ap-m5 (revue de code ba07fed1) : jamais « libellé : » suivi de rien.
  return details.length ? `${label} : ${details.join(" ")}` : t("app.rich_text.field_refused", { label });
}

function blank<T>(make: () => T): Record<TextKey, T> {
  return Object.fromEntries(TEXT_KEYS.map((key) => [key, make()])) as Record<TextKey, T>;
}

interface Preview {
  html: string;
  text: string;
  doc: RichDoc;
}
function preview(key: TextKey, body: Record<string, unknown>) {
  return api<Preview>("/app/admin/rich_text/preview", {
    method: "POST",
    // kiosk : même HTML que la tablette (liens rendus en texte, décision d'Axionyx du 08/12 04h34).
    body: JSON.stringify({ profile: "short", context: `site_text.${key}`, kiosk: true, ...body }),
  });
}

// Lecture : settings.texts_doc (point 15). Le serveur y met aussi chaque texte d'avant, converti SANS PERTE à la lecture
// (RichText::Translations, aucun signe interprété) : jamais de conversion Markdown ici, qui lirait « *…* » comme de
// l'italique (Axionyx, reprise du 08/12).
async function load() {
  const detail = await api<{ site: { settings: { texts_doc?: Partial<Record<TextKey, Docs>> } } }>(
    `/app/admin/sites/${encodeURIComponent(props.site)}`,
  );
  const settings = detail.site.settings;
  const loaded = blank<Docs>(() => ({}));
  for (const key of TEXT_KEYS) {
    for (const locale of locales) {
      const doc = settings.texts_doc?.[key]?.[locale];
      if (doc) loaded[key][locale] = doc;
    }
  }
  docs.value = loaded;
  dirty.value = false;
  emit("dirty", false);
  // Le jumeau reçoit aussitôt les textes de l'onglet (même rendu que la tablette) et remesure leur contraste : l'onglet,
  // ouvert après le chargement du jumeau, n'avait pas reçu la première mesure (réserve du regeste du 08/12 06h23).
  void push().catch(() => undefined);
}
watch(
  () => props.site,
  () => void load(),
  { immediate: true },
);

// Jumeau : texte brut (site_texts, theme.texts, toujours lus) et HTML du rendu serveur (*_html), pour chaque langue.
let pushSeq = 0;
async function push() {
  if (!docs.value) return;
  const seq = ++pushSeq;
  const current = docs.value;
  const text = blank<Partial<Record<string, string>>>(() => ({}));
  const html: Rendered = blank(() => ({}));
  await Promise.all(
    TEXT_KEYS.flatMap((key) =>
      locales.map(async (locale) => {
        const doc = current[key][locale];
        if (isBlank(doc)) return;
        const rendered = await preview(key, { doc });
        text[key][locale] = rendered.text;
        html[key][locale] = rendered.html;
      }),
    ),
  );
  // Poignée du jumeau (contrat §8 : twin.push) : un appel, pas une mutation de la prop.
  const handle = props.twin;
  if (seq === pushSeq) handle?.push("texts", { site: text, site_html: html });
}
let pushTimer: number | undefined;
function schedulePush() {
  window.clearTimeout(pushTimer);
  pushTimer = window.setTimeout(() => void push().catch(() => undefined), 250);
}

function change(key: TextKey, value: Docs) {
  if (!docs.value) return;
  docs.value = { ...docs.value, [key]: value };
  // Revue ap-m5 : le message de refus du champ tombe dès qu'on le corrige, pas au prochain enregistrement.
  if (fieldErrors.value[key]) fieldErrors.value = { ...fieldErrors.value, [key]: undefined };
  dirty.value = true;
  message.value = null;
  emit("dirty", true);
  props.twin?.show(SCREEN[key]);
  schedulePush();
}
function focusText(key: TextKey) {
  props.twin?.show(SCREEN[key]);
}

// Contraste mesuré par la tablette simulée (kiosk/design/text_contrast.ts ; décision d'Axionyx du 08/12 04h56, geste tôt
// M2) : une couleur de texte sous 4,5:1 contre le fond de SA zone dans le gabarit affiché est signalée sous son champ.
// Jamais un refus. Seules les zones visibles à l'écran sont remesurées ; l'avertissement des autres est gardé.
interface Low {
  key: string;
  ratio: number;
  sample: string;
}
const lowContrast = ref<Partial<Record<TextKey, Low>>>({});
function onTwinMessage(event: MessageEvent) {
  const data = event.data as { source?: string; v?: number; type?: string; code?: string; detail?: unknown };
  const frame = document.querySelector<HTMLIFrameElement>("iframe.tablet-twin__screen");
  if (event.origin !== window.location.origin || !frame || event.source !== frame.contentWindow) return;
  if (
    data?.source !== "seuil-twin" ||
    data.v !== 1 ||
    data.type !== "notice" ||
    data.code !== "text_contrast"
  )
    return;
  const detail = data.detail as { present?: string[]; low?: Low[] } | undefined;
  const next = { ...lowContrast.value };
  for (const key of detail?.present ?? []) delete next[key as TextKey];
  for (const item of detail?.low ?? [])
    if ((TEXT_KEYS as readonly string[]).includes(item.key)) next[item.key as TextKey] = item;
  lowContrast.value = next;
}
onMounted(() => window.addEventListener("message", onTwinMessage));
onBeforeUnmount(() => window.removeEventListener("message", onTwinMessage));
watch(
  () => props.site,
  () => (lowContrast.value = {}),
);

async function save() {
  if (!docs.value) return;
  busy.value = true;
  failure.value = null;
  fieldErrors.value = {};
  try {
    await api(`/app/admin/sites/${encodeURIComponent(props.site)}`, {
      method: "PATCH",
      body: JSON.stringify({ settings: { texts_doc: docs.value } }),
    });
    dirty.value = false;
    message.value = t("app.studio.texts.saved");
    emit("dirty", false);
    emit("saved");
  } catch (e) {
    const refused = refusals(e);
    if (!refused.length) {
      failure.value = t("app.studio.texts.failed");
      return;
    }
    const details = ((e as ApiError).payload as { details?: string[] } | null)?.details ?? [];
    const errors: Partial<Record<TextKey, string>> = {};
    for (const f of refused) errors[f.field as TextKey] ??= refusalMessage(f, details);
    fieldErrors.value = errors;
    const first = refused[0]!;
    await nextTick();
    await goToRefusedField(`site_text_${first.field}`, first.locale, first.code === "too_long");
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <div class="studio-texts" data-testid="texts-tab">
    <h2>{{ t("app.studio.texts.title") }}</h2>
    <p class="studio-texts__hint">{{ t("app.studio.texts.hint") }}</p>
    <template v-if="docs">
      <div
        v-for="key in TEXT_KEYS"
        :key="key"
        class="studio-texts__field"
        :data-testid="`texts-${key}`"
        @focusin="focusText(key)"
      >
        <RichTranslationsField
          :model-value="docs[key]"
          :name="`site_text_${key}`"
          :error="fieldErrors[key]"
          :label="t(`app.studio.texts.fields.${key}`)"
          :locales="locales"
          profile="short"
          :context="`site_text.${key}`"
          @update:model-value="(value: Docs) => change(key, value)"
        />
        <p class="studio-texts__where">{{ t(`app.studio.texts.where.${SCREEN[key]}`) }}</p>
        <p
          v-if="lowContrast[key]"
          class="notice-info studio-notice--warn"
          role="status"
          :data-testid="`text-contrast-${key}`"
        >
          {{
            t("app.studio.texts.low_contrast", {
              sample: lowContrast[key]!.sample,
              ratio: formatRatio(lowContrast[key]!.ratio, locale),
              minimum: formatRatio(AA, locale),
            })
          }}
        </p>
      </div>
      <div class="studio-texts__actions">
        <button
          type="button"
          class="button"
          :disabled="!dirty || busy"
          data-testid="texts-save"
          @click="save"
        >
          {{ t("app.studio.texts.save") }}
        </button>
        <p v-if="message" class="notice-info" role="status">{{ message }}</p>
        <p v-if="failure" class="notice-info studio-notice--alert" role="alert">{{ failure }}</p>
      </div>
    </template>
  </div>
</template>
