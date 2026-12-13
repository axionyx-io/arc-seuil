<script setup lang="ts">
// Jumeau de tablette (V2-17/18, contrat du jumeau et de la publication §5) : le VRAI kiosque de l'entité sur ce site, dans une
// iframe de même origine (/kiosk/design/:token, seule page encadrable), à la taille d'un iPad (1024×768 ou 768×1024)
// mise à l'échelle de la place disponible. Le brouillon non enregistré est poussé par postMessage à chaque changement :
// la tablette simulée change sans aller-retour serveur. Jeton de 10 min renouvelé avant échéance.
import { computed, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { api } from "@/lib/api";

const props = withDefaults(
  defineProps<{
    site: string;
    orientation?: "landscape" | "portrait";
    locale?: string;
    parts?: Record<string, unknown>;
    screen?: string;
    label: string;
    // DECISIONS Axionyx 03/12 05h34 : intégré, le jumeau est un aperçu hors tabulation ; en plein écran (« Essayer la
    // tablette ») le focus y entre, avec un anneau, et Échap ressort (relayé par le pont, voir « escape »). Tant que le
    // pont n'a pas dit « ready », le cadre est inerte : Échap n'y serait relayé par personne (base+1 m1).
    interactive?: boolean;
    // Point 17 : blocs de l'accueil saisissables au doigt ou à la souris (onglet Apparence) ; le dépôt est émis (« move »).
    arrange?: boolean;
  }>(),
  { orientation: "landscape", locale: "fr", parts: () => ({}), screen: "welcome" },
);
const emit = defineEmits<{
  ready: [];
  screen: [name: string];
  error: [reason: string, detail?: unknown];
  escape: [];
  // Mesure du rendu signalée par la tablette simulée (DECISIONS 04h17 : contraste du logo, jamais un refus).
  notice: [code: string, value: number | null];
  // Point 17 : dépôt d'un bloc à une place valide, dépôt refusé (zone pleine), garde-fous mesurés après chaque rendu.
  move: [move: { block: string; zone: string; index: number }];
  moveRefused: [move: { block: string; zone: string }];
  guards: [
    problems: { code: string; block?: string; zone?: string }[],
    zones: Record<string, string[]>,
    render: number,
  ];
}>();

const SOURCE = "seuil-twin";
const RENEW_BEFORE_MS = 60_000;
const frame = ref<HTMLIFrameElement | null>(null);
const box = ref<HTMLElement | null>(null);
const url = ref<string | null>(null);
const ready = ref(false);
const scale = ref(1);
let renewTimer: number | undefined;
let observer: ResizeObserver | undefined;

const size = computed(() => (props.orientation === "portrait" ? { w: 768, h: 1024 } : { w: 1024, h: 768 }));
// Variables CSS posées par CSSOM (jamais d'attribut style écrit dans le HTML : CSP sans unsafe-inline).
const frameVars = computed(() => ({
  "--twin-w": `${size.value.w}px`,
  "--twin-h": `${size.value.h}px`,
  "--twin-scale": String(scale.value),
}));

async function open() {
  const session = await api<{ url: string; expires_at: string }>("/app/admin/kiosk_design_sessions", {
    method: "POST",
    body: JSON.stringify({ site: props.site }),
  });
  ready.value = false;
  url.value = session.url;
  window.clearTimeout(renewTimer);
  const wait = Math.max(5_000, new Date(session.expires_at).getTime() - Date.now() - RENEW_BEFORE_MS);
  renewTimer = window.setTimeout(() => void open().catch(() => emit("error", "session")), wait);
}

function post(type: string, extra: Record<string, unknown> = {}) {
  const target = frame.value?.contentWindow;
  if (!target || !ready.value) return;
  // Copie sérialisable (un brouillon réactif Vue n'est pas clonable tel quel).
  target.postMessage(
    JSON.parse(JSON.stringify({ source: SOURCE, v: 1, type, ...extra })),
    window.location.origin,
  );
}

function pushAll() {
  post("locale", { locale: props.locale });
  post("parts", { parts: props.parts });
  post("screen", { screen: props.screen });
  post("arrange", { on: !!props.arrange });
}

function onMessage(event: MessageEvent) {
  const data = event.data as { source?: string; v?: number; type?: string; [k: string]: unknown };
  if (event.origin !== window.location.origin || event.source !== frame.value?.contentWindow) return;
  if (data?.source !== SOURCE || data.v !== 1) return;
  if (data.type === "ready") {
    ready.value = true;
    pushAll();
    emit("ready");
  } else if (data.type === "screen" && typeof data.screen === "string") emit("screen", data.screen);
  else if (data.type === "error") emit("error", String(data.reason ?? "unknown"), data.parts);
  else if (data.type === "escape") emit("escape");
  else if (data.type === "focus" || data.type === "blur") syncFocus();
  else if (data.type === "move" && typeof data.block === "string" && typeof data.zone === "string")
    emit("move", { block: data.block, zone: data.zone, index: Number(data.index) || 0 });
  else if (data.type === "move_refused" && typeof data.block === "string" && typeof data.zone === "string")
    emit("moveRefused", { block: data.block, zone: data.zone });
  else if (data.type === "guards" && Array.isArray(data.problems))
    emit(
      "guards",
      data.problems as { code: string; block?: string; zone?: string }[],
      (data.zones ?? {}) as Record<string, string[]>,
      Number(data.render) || 0,
    );
  else if (data.type === "notice" && typeof data.code === "string")
    emit("notice", data.code, typeof data.value === "number" ? data.value : null);
}

// Échelle = place de l'écran DANS le cadre de l'iPad : largeur disponible moins le cadre (marges intérieures de
// .tablet-twin__device, mesurées) ; sinon l'appareil dépassait de sa colonne (verdict du geste lot 4 : +16 px à 390 et
// 768, +8 px à 1024, page qui défile en largeur).
function fit() {
  const width = box.value?.clientWidth ?? size.value.w;
  const device = box.value?.querySelector<HTMLElement>(".tablet-twin__device");
  const style = device ? getComputedStyle(device) : null;
  const frame = style ? parseFloat(style.paddingLeft) + parseFloat(style.paddingRight) : 0;
  scale.value = Math.max(0.1, Math.min(1, (width - frame) / size.value.w));
}

watch(
  () => props.parts,
  () => post("parts", { parts: props.parts }),
  { deep: true },
);
watch(
  () => props.locale,
  () => post("locale", { locale: props.locale }),
);
watch(
  () => props.screen,
  () => post("screen", { screen: props.screen }),
);
watch(
  () => props.arrange,
  () => post("arrange", { on: !!props.arrange }),
);
watch(size, fit);
watch(
  () => props.site,
  () => void open().catch(() => emit("error", "session")),
);

// Focus DANS la tablette (plein écran « Essayer la tablette ») : Chromium n'applique pas :focus au cadre quand le focus
// est dans sa page, et Firefox ne donne à la page de la tablette aucun évènement « focus » quand Tab y entre (regeste
// clavier G 07/12, M2). Le Studio lit donc lui-même où est le focus (le cadre est l'élément actif de la page) à chaque
// mouvement de focus de la page, et quand le pont signale « focus »/« blur ». L'anneau est porté par la coque (classe
// --focused), jamais par le cadre mis à l'échelle (≈ 1 px à 390, M1).
const focused = ref(false);
let focusTimers: number[] = [];
function syncFocus() {
  focusTimers.forEach((id) => window.clearTimeout(id));
  // Après le mouvement : pendant l'évènement, l'élément actif n'est pas encore le cadre dans tous les moteurs ; Firefox
  // ne le pose parfois qu'un peu plus tard, d'où une seconde lecture.
  const read = () => {
    focused.value = !!frame.value && document.activeElement === frame.value;
  };
  focusTimers = [window.setTimeout(read, 0), window.setTimeout(read, 80)];
}
// Firefox (regeste clavier G 07/12, M2) : au Tab qui ENTRE dans la tablette, la page ne reçoit ni focusout, ni blur, ni
// message ; seule la touche, pressée ici avant que le focus ne parte, est vue. Elle déclenche donc aussi la lecture.
function onTabKey(event: KeyboardEvent) {
  if (event.key === "Tab") syncFocus();
}
const FOCUS_EVENTS = [
  [window, "blur"],
  [window, "focus"],
  [document, "focusin"],
  [document, "focusout"],
] as const;
const KEY_EVENTS = ["keydown", "keyup"] as const;
onMounted(() => {
  window.addEventListener("message", onMessage);
  FOCUS_EVENTS.forEach(([target, type]) => target.addEventListener(type, syncFocus));
  KEY_EVENTS.forEach((type) => document.addEventListener(type, onTabKey, true));
  observer = new ResizeObserver(fit);
  if (box.value) observer.observe(box.value);
  fit();
  void open().catch(() => emit("error", "session"));
});
onBeforeUnmount(() => {
  window.removeEventListener("message", onMessage);
  FOCUS_EVENTS.forEach(([target, type]) => target.removeEventListener(type, syncFocus));
  KEY_EVENTS.forEach((type) => document.removeEventListener(type, onTabKey, true));
  observer?.disconnect();
  window.clearTimeout(renewTimer);
  focusTimers.forEach((id) => window.clearTimeout(id));
});

defineExpose({ ready, scale });
</script>

<template>
  <div ref="box" class="tablet-twin" :data-orientation="orientation" :style="frameVars">
    <div class="tablet-twin__device" :class="{ 'tablet-twin__device--focused': focused }">
      <iframe
        v-if="url"
        ref="frame"
        class="tablet-twin__screen"
        :src="url"
        :title="label"
        :tabindex="interactive && ready ? 0 : -1"
        :inert="(interactive && !ready) || undefined"
        data-testid="twin-frame"
        referrerpolicy="no-referrer"
      ></iframe>
    </div>
  </div>
</template>
