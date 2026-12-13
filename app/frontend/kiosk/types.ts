import type { FlowRule } from "@/lib/flowRules";
import type { JourneyDocument } from "@/lib/journey";

export type Translations = Partial<Record<string, string>>;

// Thème du kiosque d'une entité sur ce site (ADM-06).
export interface KioskTheme {
  colors: { primary?: string; accent?: string };
  texts: Partial<Record<"welcome" | "farewell", Translations>>;
  // Mêmes textes en HTML de notre rendu serveur assaini (V2 point 15), par langue ; seule source d'un v-html.
  texts_html?: Partial<Record<"welcome" | "farewell", Translations>>;
  assets: Partial<Record<"logo" | "logo_alt" | "background", string>>;
}

export interface KioskField {
  key: string;
  kind: "text" | "list" | "boolean" | "date";
  required: boolean;
  standard: boolean;
  label_i18n: Translations;
  options: { value: string; label_i18n: Translations }[];
}

// Type de visiteur et son parcours (ADM-04) avec les champs visibles de son formulaire (ADM-05).
export interface KioskVisitorType {
  public_id: string;
  key: string;
  name_i18n: Translations;
  flow: string[];
  // Règles conditionnelles du parcours (ADM-14) : écran sauté selon une réponse du formulaire.
  flow_rules?: FlowRule[];
  // Parcours servi (V2-14, E5) : graphe que la tablette joue (lib/journey.ts), même source que le serveur.
  journey?: JourneyDocument;
  // Visite de groupe (KIO-10) : le responsable indique le nombre de participants.
  group_visit?: boolean;
  // NOT-07 : le type remet un accès Wi-Fi (accord SMS proposé au kiosque).
  send_wifi?: boolean;
  // Cases SMS de l'arrivée sans rendez-vous (règle SmsConsentOffer du serveur, accord par usage) : accès Wi-Fi de cette
  // visite ; rappels des visites suivantes (accord durable).
  sms_wifi_offered?: boolean;
  sms_reminders_offered?: boolean;
  fields: KioskField[];
}

// Part « appearance » publiée (V2-17) : document de mise en page figé et variantes de la couleur de marque.
export interface KioskAppearance {
  layout: { schema: number; theme: { primary: string; [key: string]: unknown }; [key: string]: unknown };
  primary_light: string | null;
  primary_dark: string | null;
  // Bloc « Texte » riche (point 17 / point 15) : HTML kiosk_html du serveur (aucun lien), par bloc et par langue saisie ;
  // absent tant qu'aucun bloc n'a de document. Jumeau : même forme, rendue par /app/admin/rich_text/preview kiosk: true.
  html?: Record<string, Partial<Record<string, string>>>;
  render?: number;
}

export interface KioskTenant {
  public_id: string;
  name: string;
  colors: { primary?: string; accent?: string } | null;
  locales: string[];
  default_locale: string;
  theme?: KioskTheme;
  site_texts?: Partial<Record<"waiting_area" | "instructions" | "badge_instructions", Translations>>;
  // Mêmes textes en HTML de notre rendu serveur assaini (V2 point 15) : récapitulatif du jumeau du Studio.
  site_texts_html?: Partial<Record<"waiting_area" | "instructions" | "badge_instructions", Translations>>;
  // RGPD-03 : texte de confidentialité de l'entité par langue.
  privacy?: Translations;
  // Même texte en HTML de notre rendu serveur assaini (V2 point 15), par langue.
  privacy_html?: Translations;
  visitor_types?: KioskVisitorType[];
  // Photo au kiosque (KIO-11) : proposée si l'entité l'a activée, avec le texte exact du consentement par langue.
  photo_enabled?: boolean;
  photo_consent?: Translations;
  // Mode « visiteurs attendus uniquement » (KIO-13) : pas d'enregistrement sans rendez-vous sur ce site.
  expected_only?: boolean;
  // Point 18 de la V2 : version publiée servie (renvoyée en X-Seuil-Release) ; null tant que rien n'est publié.
  release?: { id: string; sha: string } | null;
  appearance?: KioskAppearance | null;
  // Jumeau du Studio (mode design) : logo et fond du BROUILLON (DECISIONS 03h52), appliqués avec la part brouillon.
  design_assets?: Record<string, string>;
}

export interface KioskContext {
  kiosk: { public_id: string; name: string } | null;
  site: { public_id: string; name: string; time_zone: string; entrance?: Record<string, string> | null };
  tenants: KioskTenant[];
  // Aperçu du parcours (ADM-08) : jeton signé, type prévisualisé ; aucune écriture côté serveur.
  preview?: {
    visitor_type: string | null;
    expires_at: string;
    token?: string;
    design?: boolean;
  } | null;
  // KIO-14 : faux en installation interne (V2, aucun lien externe).
  remote_allowed?: boolean;
  // Enregistrement sans contact (KIO-14) : ce navigateur est le téléphone du visiteur, au nom de ce kiosque.
  remote?: { token: string; expires_at: string } | null;
  locale: string;
  // Empreinte de la configuration chargée ; le battement dit quand elle change (audit neutre du 26/11).
  config_version?: string;
}

// Consignes de sécurité dues à l'écran « safety » (KIO-12) : texte brut, le même en HTML de notre rendu serveur assaini
// (V2 point 15) et URL de la vidéo courte.
export interface KioskSafety {
  text: string | null;
  html?: string | null;
  video: string | null;
}

// Actions proposées à l'accueil (KIO-03, KIO-04, KIO-07) et « Je suis déjà venu·e » (V2-2). Le pointage des employés
// (OPT-02) a quitté le kiosque (V2-1).
export type KioskAction = "announced" | "returning" | "unannounced" | "leaving";

// Salutation rendue par le serveur dans chaque langue de l'entité (V2-4) : « Bonjour Madame Exempla », « Au revoir … ».
export type Greeting = Partial<Record<string, { hello: string; goodbye: string }>>;

// Faits servis par le serveur à la confirmation d'une identification (contrat du lot 14, contrat des faits du retour) :
// deux booléens seuls ; policy_due absent quand le serveur ne l'a pas calculé.
export interface KioskFacts {
  returning: boolean;
  policy_due?: boolean;
}

// Candidat d'une identification (décision d'Axionyx de 22h00) : référence scellée et « Marie C. », rien d'autre.
export interface IdentityCandidate {
  ref: string;
  label: string;
  kind?: "appointment" | "returning" | "departure";
}

// Réponse de la confirmation (« C'est bien moi », ou le nom touché dans « Qui êtes-vous ? »).
export interface IdentityConfirmed {
  kind: "appointment" | "returning" | "departure";
  token: string;
  greeting: Greeting;
  host?: { name: string };
  visitor_type?: string;
  locale?: string | null;
  facts?: KioskFacts;
  // Type de la visite annoncée absent de l'accueil (retiré, pas encore publié) : V2-14, E6.
  type?: KioskVisitorType;
  // « Déjà venu·e » (point 2 de la fiche V2) : fiche du contact servie par le serveur, à la place de « C'est bien vous ? ».
  card?: ReturningCard;
}

// Fiche du contact : en clair (value) pour civilité, prénom, nom, entreprise, fonction ; e-mail et téléphone jamais en
// valeur, seulement une indication masquée (hint, « •••• 53 »), à ressaisir pour les changer.
export interface ReturningCardField {
  key: string;
  label: string;
  value: string | null;
  hint?: string | null;
}
export interface ReturningCard {
  fields: ReturningCardField[];
}

// Règlement à signer au kiosque (KIO-05) : HTML assaini par le serveur (SafeMarkdown).
export interface KioskPolicy {
  id: string;
  version: number;
  kind: string;
  title: string;
  html: string;
  locale?: string;
  fallback?: boolean;
}
// Tâche de l'intervenant (VIS-11), désignée par son rang (« t0 »…), jamais par un id.
export interface KioskTask {
  id: string;
  label: string;
  kind: "checklist" | "ppe";
  required: boolean;
  confirmed: boolean;
}
