import type { Consumer } from "@rails/actioncable";
import { shared } from "@/lib/cable";
import { api } from "@/lib/api";

// Nom de l'entité dans la barre du haut (ADM-01, ordre d'Axionyx du 28/11) : un renommage fait
// ailleurs (autre compte, autre onglet) arrive par le signal sans donnée de TenantChannel, puis le contexte est relu en
// HTTP. Un signal manqué (WebSocket tombé, onglet en veille, renommage hors écran) est rattrapé au retour sur l'onglet
// (visibilitychange). Pas d'interrogation périodique : le nom change rarement. Si la SESSION a changé d'entité (choix
// fait dans un autre onglet), l'écran courant montrerait les données d'une autre entité : la page est rechargée.
export interface TenantRef {
  name: string;
  public_id: string;
}
export interface TenantWatchOptions {
  connect?: () => Consumer;
  fetchContext?: () => Promise<{ tenant: TenantRef }>;
  reload?: () => void;
  doc?: Document;
}

export function watchTenant(
  current: () => TenantRef | null,
  apply: (tenant: TenantRef) => void,
  {
    connect = shared, // le WebSocket unique de l'onglet (lib/cable.ts)
    fetchContext = () => api<{ tenant: TenantRef }>("/app/context"),
    reload = () => window.location.reload(),
    doc = document,
  }: TenantWatchOptions = {},
): () => void {
  const start = current();
  if (!start) return () => undefined;
  let inflight = false;
  const refresh = async () => {
    if (inflight) return;
    inflight = true;
    try {
      const { tenant } = await fetchContext();
      const now = current();
      if (now && tenant.public_id !== now.public_id) reload();
      else if (now && tenant.name !== now.name) apply(tenant);
    } catch {
      // Lecture manquée (réseau, session close) : l'ancien nom reste, la prochaine occasion relira.
    } finally {
      inflight = false;
    }
  };
  const onVisible = () => {
    if (doc.visibilityState !== "hidden") void refresh();
  };
  doc.addEventListener("visibilitychange", onVisible);
  let subscription: { unsubscribe(): void } | null = null;
  try {
    subscription = connect().subscriptions.create(
      { channel: "TenantChannel", tenant: start.public_id },
      {
        received(data: unknown) {
          if ((data as { type?: string } | null)?.type === "changed") void refresh();
        },
      },
    );
  } catch {
    subscription = null; // pas de WebSocket : le retour sur l'onglet suffit
  }
  return () => {
    doc.removeEventListener("visibilitychange", onVisible);
    subscription?.unsubscribe();
  };
}
