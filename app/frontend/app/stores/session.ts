import { defineStore } from "pinia";
import type { AppContext, BadgeMode } from "@/app/types";

// Contexte de session du back-office : utilisateur, entité choisie, permissions fines (§4.1).
export const useSessionStore = defineStore("session", {
  state: () => ({ context: null as AppContext | null }),
  getters: {
    user: (s) => s.context?.user ?? null,
    tenant: (s) => s.context?.tenant ?? null,
    permissions: (s) => s.context?.permissions ?? [],
    timeZone: (s) => s.context?.time_zone ?? "Europe/Zurich",
    approvalsPending: (s) => s.context?.approvals_pending ?? 0,
    badgeMode: (s): BadgeMode => s.context?.badge_mode ?? "exos",
  },
  actions: {
    boot(context: AppContext) {
      this.context = context;
    },
    // Compteur « à approuver » de la barre du haut, relu par l'écran Approbations.
    setApprovalsPending(count: number) {
      if (this.context) this.context.approvals_pending = count;
    },
    can(permission: string) {
      return this.permissions.includes(permission);
    },
  },
});

// V2-13 : réglage « Badges » de l'entité de la session ; « exos » (comportement d'avant) sans session chargée (écran
// monté seul, sans Pinia).
export function sessionBadgeMode(): BadgeMode {
  return sessionStoreIfAny()?.badgeMode ?? "exos";
}

// Store de session s'il existe une Pinia (installée dans l'application ou active), null sinon. Jamais getActivePinia()
// dans un setup : il y fait inject(piniaSymbol) SANS valeur par défaut, et Vue avertit « injection "Symbol(pinia)" not
// found » quand l'écran est monté seul (2 411 avertissements dans Vitest, lot du 11/12, item 4). useSessionStore() fait
// la même résolution par inject(piniaSymbol, null), muette, puis la Pinia active ; sans aucune, il lève.
export function sessionStoreIfAny(): ReturnType<typeof useSessionStore> | null {
  try {
    return useSessionStore();
  } catch {
    return null;
  }
}
