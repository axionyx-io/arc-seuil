import type { Component } from "vue";
import Welcome from "@/kiosk/views/Welcome.vue";
import TypeChoice from "@/kiosk/views/TypeChoice.vue";
import Identity from "@/kiosk/views/Identity.vue";
import HostSearch from "@/kiosk/views/HostSearch.vue";
import Form from "@/kiosk/views/Form.vue";
import Summary from "@/kiosk/views/Summary.vue";
import Expected from "@/kiosk/views/Expected.vue";
import Policy from "@/kiosk/views/Policy.vue";
import Departure from "@/kiosk/views/Departure.vue";
import Returning from "@/kiosk/views/Returning.vue";
import Tasks from "@/kiosk/views/Tasks.vue";
import Safety from "@/kiosk/views/Safety.vue";
import Photo from "@/kiosk/views/Photo.vue";
// Écrans du kiosque par nom (store.screen) : accueil, choix du type, puis les écrans du parcours ADM-04
// (identity, host, form, policy, summary) et les parcours d'arrivée attendue et de départ. Chaque branche du
// lot 1 ajoute les siens ; une action dont le premier écran manque reste inactive à l'accueil.
export const SCREENS: Record<string, Component> = {
  welcome: Welcome,
  type: TypeChoice,
  identity: Identity,
  host: HostSearch,
  form: Form,
  summary: Summary,
  expected: Expected,
  policy: Policy,
  tasks: Tasks,
  safety: Safety,
  photo: Photo,
  departure: Departure,
  returning: Returning,
};
export function available(screen: string): boolean {
  return screen in SCREENS;
}
