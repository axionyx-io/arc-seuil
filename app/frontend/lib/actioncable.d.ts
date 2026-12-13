// Déclarations minimales de @rails/actioncable (le paquet ne fournit pas de types) : ce que lib/cable.ts utilise.
declare module "@rails/actioncable" {
  export interface Subscription {
    unsubscribe(): void;
  }
  export interface SubscriptionCallbacks {
    connected?(): void;
    disconnected?(): void;
    rejected?(): void;
    received?(data: unknown): void;
  }
  export interface Consumer {
    subscriptions: {
      create(channel: Record<string, string>, callbacks: SubscriptionCallbacks): Subscription;
    };
    disconnect(): void;
  }
  export function createConsumer(url?: string): Consumer;
}
