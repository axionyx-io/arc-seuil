// Onglet Textes (V2 point 15 ; écrit par Axionyx, repris par Axionyx le 08/12) déclaré à la coquille du Studio (contrat du jumeau et de la publication §8).
import { registerStudioTab } from "@/app/studio/tabs";

registerStudioTab({
  key: "texts",
  part: "texts",
  labelKey: "app.studio.tabs.texts",
  layout: "split",
  component: () => import("@/app/studio/texts/TextsTab.vue"),
});
