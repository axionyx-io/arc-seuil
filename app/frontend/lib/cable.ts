import { createConsumer, type Consumer } from "@rails/actioncable";
// Temps réel du back-office (REC-02, URG-03) : un seul WebSocket par onglet vers /cable, authentifié par le cookie de
// session. Les canaux ne portent qu'un signal « changed » : la vue relit ses données par HTTP. Si le canal est
// refusé ou tombe, la vue se rafraîchit toutes les 5 s jusqu'au retour du WebSocket (repli exigé par PERF-04).
export const FALLBACK_MS = 5000;
let consumer: Consumer | null = null;
export function shared(): Consumer {
  consumer ??= createConsumer("/cable");
  return consumer;
}
export interface LiveHandle {
  stop(): void;
}
export interface LiveOptions {
  connect?: () => Consumer;
  // true quand le WebSocket est abonné, false en repli par interrogation (indicateur affiché par la vue).
  onStatus?: (connected: boolean) => void;
}
export function live(
  channel: Record<string, string>,
  refresh: () => void,
  { connect = shared, onStatus }: LiveOptions = {},
): LiveHandle {
  let timer: ReturnType<typeof setInterval> | null = null;
  const fallback = () => {
    onStatus?.(false);
    timer ??= setInterval(refresh, FALLBACK_MS);
  };
  const subscription = connect().subscriptions.create(channel, {
    connected() {
      if (timer) clearInterval(timer);
      timer = null;
      onStatus?.(true);
      refresh();
    },
    disconnected: fallback,
    rejected: fallback,
    received(data) {
      const type = (data as { type?: string } | null)?.type;
      if (type === "changed") refresh();
      // Droits retirés côté serveur (partage, session) : repli sur l'interrogation, qui applique les droits du moment.
      if (type === "revoked") {
        fallback();
        refresh();
      }
    },
  });
  // Tant que le WebSocket n'est pas établi, l'interrogation garantit la fraîcheur.
  fallback();
  return {
    stop() {
      subscription.unsubscribe();
      if (timer) clearInterval(timer);
      timer = null;
    },
  };
}
