// Onglets du Studio de la tablette (V2-17/18, contrat du jumeau et de la publication §8) : chaque lot ajoute UNE déclaration.
// La coquille (views/admin/Studio.vue) monte l'onglet actif dans <section class="studio-work" data-tab="…"> et pose
// data-layout sur <main class="studio-workspace"> : la grille ne dépend que de ces sélecteurs, jamais de l'onglet.
import type { Component } from "vue";

export type StudioLayout = "work-main" | "tablet-main" | "split";

export interface StudioTab {
  key: string;
  part: string;
  labelKey: string;
  layout: StudioLayout;
  component: () => Promise<Component | { default: Component }>;
}

const tabs: StudioTab[] = [];

export function registerStudioTab(tab: StudioTab): void {
  const index = tabs.findIndex((t) => t.key === tab.key);
  if (index >= 0) tabs.splice(index, 1, tab);
  else tabs.push(tab);
}

export function studioTabs(): readonly StudioTab[] {
  return tabs;
}

// Ordre affiché, quels que soient les lots branchés : Parcours, Apparence, Textes.
export const TAB_ORDER = ["journeys", "appearance", "texts"];

// Point 14 (V2-14) : onglet « Parcours ».
registerStudioTab({
  key: "journeys",
  part: "journeys",
  labelKey: "app.studio.tabs.journeys",
  layout: "work-main",
  component: () => import("@/app/studio/journeys/JourneysTab.vue"),
});
