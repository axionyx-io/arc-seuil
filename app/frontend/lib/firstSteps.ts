import { ref } from "vue";
// Premier usage guidé du back-office (ADR-0027, étape 3) : le panneau « Premiers pas » de l'accueil reste affiché tant
// qu'il n'a pas été masqué. Le choix est retenu dans le navigateur, comme le thème (réglage de présentation, aucune
// donnée personnelle) ; sans stockage (navigation privée), il vaut pour la page seulement. « Revoir les premiers pas »,
// dans le menu du compte, le rouvre.
const KEY = "seuil.first_steps";

export function firstStepsDismissed(): boolean {
  try {
    return localStorage.getItem(KEY) === "dismissed";
  } catch {
    return false;
  }
}

export const firstStepsVisible = ref(!firstStepsDismissed());

export function setFirstStepsVisible(visible: boolean): void {
  firstStepsVisible.value = visible;
  try {
    if (visible) localStorage.removeItem(KEY);
    else localStorage.setItem(KEY, "dismissed");
  } catch {
    // stockage indisponible : le choix vaut pour la page seulement
  }
}
