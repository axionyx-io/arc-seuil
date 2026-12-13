// Réponse de GET /app/admin/kiosk_releases (V2-18, KioskReleasesController#overview).
export interface ReleaseRow {
  id: string;
  number: number;
  state: "scheduled" | "published" | "superseded" | "cancelled";
  publish_at: string;
  sha: string;
  author: string | null;
}
export type KioskState = "up_to_date" | "busy" | "failed" | "offline" | "pending" | "unknown";
export interface Overview {
  site: { public_id: string; name: string; time_zone: string };
  server_time: string;
  published: ReleaseRow | null;
  scheduled: ReleaseRow | null;
  draft: {
    changed_since_published: boolean;
    // n°1 « accueil d'avant le Studio » et brouillon jamais enregistré (démo V2 07/12) : « proposé », jamais « modifié ».
    initial?: boolean;
    changed_since_scheduled: boolean;
    parts?: Record<string, unknown> | null;
    problems: Record<string, string[]>;
  };
  kiosks: {
    id: string;
    name: string;
    state: KioskState;
    applied_at: string | null;
    last_seen_at: string | null;
  }[];
  suggestion: {
    at: string;
    basis: "history" | "default";
    weekday: number;
    weeks: number;
    after_hour: number | null;
    expected: number | null;
  };
  history: ReleaseRow[];
}
// Demande envoyée à POST (publier) et PATCH (modifier l'heure) : un seul mode à la fois.
export type PublishWhen =
  { when: "now" } | { when: "in"; minutes: number } | { when: "at"; date: string; time: string };
