// Onglet Apparence (V2-17, propriétaire : lot 4) déclaré à la coquille du Studio (contrat du jumeau et de la publication §8).
import { registerStudioTab } from "@/app/studio/tabs";

registerStudioTab({
  key: "appearance",
  part: "appearance",
  labelKey: "app.studio.tabs.appearance",
  layout: "tablet-main",
  component: () => import("@/app/studio/appearance/AppearanceTab.vue"),
});
