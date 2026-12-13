// Orientation de l'écran pour le moteur de gabarits : même critère que les feuilles du kiosque (media query
// « orientation »), suivi par matchMedia (aucune mesure de mise en page en JavaScript).
import { onBeforeUnmount, ref } from "vue";
import type { Orientation } from "@/kiosk/layout/layout";

export function useOrientation() {
  const query =
    typeof window !== "undefined" && window.matchMedia ? window.matchMedia("(orientation: portrait)") : null;
  const orientation = ref<Orientation>(query?.matches ? "portrait" : "landscape");
  const update = () => (orientation.value = query?.matches ? "portrait" : "landscape");
  query?.addEventListener("change", update);
  onBeforeUnmount(() => query?.removeEventListener("change", update));
  return orientation;
}
