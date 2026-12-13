import { ref } from "vue";

// Message à montrer sur l'écran suivant après une navigation (ex. « Visite enregistrée. » sur la liste des visites,
// audit neutre du 26/11) : posé avant router.push, lu une seule fois par l'écran d'arrivée.
const pending = ref<string | null>(null);

export function setPendingNotice(message: string) {
  pending.value = message;
}

export function takePendingNotice(): string | null {
  const message = pending.value;
  pending.value = null;
  return message;
}
