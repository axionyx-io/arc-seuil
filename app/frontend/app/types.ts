import type { RichDoc } from "@/lib/rich_text/schema";
export interface AppContext {
  time_zone?: string;
  user: { name: string; login: string };
  tenant: { name: string; public_id: string };
  permissions: string[];
  locale: string;
  // VIS-16 : approbateur d'au moins une visite possible (responsable d'un collaborateur, ou droit d'approuver).
  approver?: boolean;
  // VIS-16 : visites que l'utilisateur peut approuver, compteur de la barre du haut.
  approvals_pending?: number;
  // ADM-01 : rôle dans plusieurs entités (menu « Changer d'entité »).
  several_tenants?: boolean;
  // V2-13 : réglage « Badges » de l'entité (aucun, numéro saisi par l'accueil, Exos).
  badge_mode?: BadgeMode;
  // Site par défaut de l'entité : exemple de la donnée « site » de l'éditeur riche (geste final du 08/12).
  default_site_name?: string | null;
}
export type BadgeMode = "none" | "number" | "exos";
// V2-13 : retour d'une saisie de numéro dans un tableau, affiché par le parent au-dessus du tableau.
export interface BadgeNumberFeedback {
  kind: "ok" | "error";
  text: string;
  duplicate: string | null;
}

// Jeton de l'API publique (INT-08) : jamais le jeton lui-même, ni l'id séquentiel (règle 3).
export interface ApiTokenRow {
  public_id: string;
  name: string;
  scopes: string[];
  expires_at: string | null;
  revoked_at: string | null;
  last_used_at: string | null;
}
export interface KioskRow {
  public_id: string;
  name: string;
  site: string;
  site_id: string;
  time_zone: string;
  printer_name: string | null;
  entrance_key?: string | null;
  entrances?: { key: string; name: string }[];
  active: boolean;
  online: boolean;
  last_seen_at: string | null;
  offline_since: string | null;
  revoked_at: string | null;
}
export type Translations = Partial<Record<string, string>>;
export interface TenantSettings {
  public_id: string;
  name: string;
  // ADM-06, KIO-01 : couleurs de l'entité (#rrggbb), absentes = couleur du produit.
  colors: Partial<Record<"primary" | "accent", string>>;
  locales: string[];
  default_locale: string;
  privacy_text: Translations;
  // Éditeur riche (V2 point 15) : document SeuilDoc par langue.
  privacy_doc?: Record<string, RichDoc | null>;
  supported_locales: string[];
  // VIS-12 : noms des visiteurs dans les annonces intranet (désactivé par défaut, Q-L3-7).
  intranet_visitor_names: boolean;
  // KIO-11 : photo des visiteurs au kiosque, avec consentement.
  photo_enabled: boolean;
  // STA-05 : entreprise gardée dans l'agrégat des heures des intervenants (désactivé par défaut).
  contractor_company_stats: boolean;
  // SECU-03 (2FA tous comptes, ajout Axionyx 27/11) : double authentification obligatoire des comptes du back-office.
  two_factor_required: boolean;
  // V2-1 (décision Q1) : pointage des employés au back-office (« Ma présence »), coupé par défaut.
  employee_presence_enabled: boolean;
  internal_install: boolean;
  policy_presign: boolean;
  wallet_pass: boolean;
  wallet_available: boolean;
  include_purpose: boolean;
  // V2-13 : badges des visiteurs (aucun, numéro saisi par l'accueil, Exos).
  badge_mode: BadgeMode;
}
// Envoi d'une notification (INT-03) : jamais de contenu, destinataire masqué.
export interface NotificationRow {
  template: string;
  status: "queued" | "sending" | "sent" | "failed" | "bounced" | "replaced";
  // Jeu de démonstration recalé : e-mail du jeu gelé d'une visite partie, liens d'origine échus (affichage seul).
  frozen_links_expired?: boolean;
  attempts: number;
  channel: string;
  recipient: string | null;
  error: string | null;
  created_at: string;
  sent_at: string | null;
  simulated: boolean;
  // Démonstration seulement (SMS remis par e-mail) : texte du SMS et relais réel (adresse masquée).
  demo_sms?: { body: string; relay: string | null; relayed_to: string | null; time_zone: string | null };
  // Démonstration seulement : l'e-mail tel que reçu (objet, texte, pièces jointes nommées).
  demo_mail?: {
    subject: string;
    text?: string;
    // Présentation « comme reçu » : blocs fermés (texte, lien par libellé, image par texte alternatif, retour à la ligne).
    blocks?: { parts: MailPart[] }[];
    attachments: { filename: string; type: string }[];
    time_zone: string | null;
  };
}
export interface MailPart {
  text?: string;
  label?: string;
  link?: boolean;
  alt?: string;
  br?: boolean;
}
export interface IntegrationsState {
  integrations: {
    domain: string;
    adapter: string;
    label: string | null;
    simulated: boolean;
    // « demo_inbox » et « demo_form » : instance de démonstration seulement (messagerie, boîte des invitations).
    mode: string;
    // INT-12 : compte qui envoie les SMS (entité ou plateforme), domaine « sms » seulement.
    account?: "tenant" | "platform";
    error?: string;
  }[];
  access_control: {
    last_real_issue_at: string | null;
    last_real_revoke_at: string | null;
    last_simulated_issue_at?: string | null;
    last_simulated_revoke_at?: string | null;
    failing: number;
    alerts: number;
  };
  resilience: {
    rescue_accounts: number;
    messaging_fallback: string | null;
    directory_mirror_synced_at: string | null;
    smtp_auth: { state: "ok" | "misconfigured"; last_refused_at: string | null };
  };
  // Instance de démonstration : invitation Outlook simulée proposée (VIS-15).
  demo?: boolean;
  // Fuseau du site par défaut, dans lequel l'invitation simulée est saisie (démonstration seulement).
  demo_invitation_zone?: string | null;
  // Panne simulée (démonstration seulement, INT-02, INT-03) : interrupteurs et e-mails retenus.
  demo_outages?: Record<"access_control" | "messaging", boolean>;
  demo_queued_emails?: number;
}
export interface DirectorySyncState {
  last_run: {
    action: "directory.synced" | "directory.sync_aborted";
    occurred_at: string;
    data: Record<string, number | string | boolean | undefined> & { reason?: string };
  } | null;
  throttle_seconds: number;
  can_force: boolean;
  // Retour de « Synchroniser maintenant » : demandée et pas encore passée (pending), ou jamais passée (stalled).
  requested_at: string | null;
  pending: boolean;
  stalled: boolean;
}
export interface KioskThemeData {
  colors: { primary?: string; accent?: string };
  texts: Partial<Record<"welcome" | "farewell", Translations>>;
  assets: Partial<Record<"logo" | "logo_alt" | "background", string>>;
}
export interface SiteSettingsData {
  colors: { primary?: string; accent?: string };
  policy_kinds: string[];
  default_site: boolean;
  hosts_mode: "all" | "list";
  host_logins: string[];
  texts: Partial<
    Record<"waiting_area" | "instructions" | "badge_instructions" | "welcome" | "farewell", Translations>
  >;
  // Éditeur riche (V2 point 15) : document SeuilDoc par texte et par langue (texte d'avant converti à la lecture).
  texts_doc?: Partial<
    Record<
      "waiting_area" | "instructions" | "badge_instructions" | "welcome" | "farewell",
      Record<string, RichDoc | null>
    >
  >;
  shared_registry: boolean;
  shared_watchlist?: boolean;
  access_control: boolean;
  badge_margin_min: number;
  default_access_profile: string | null;
  label_width_mm: number;
  label_height_mm: number;
  wifi_enabled: boolean;
  // KIO-13 : visiteurs attendus uniquement sur ce site.
  expected_only?: boolean;
  // VIS-14 : rappel au visiteur la veille, à partir de l'heure du site.
  reminder_enabled?: boolean;
  reminder_at?: string;
  // REC-09 : alerte à l'hôte si son visiteur dépasse l'heure prévue, après la marge.
  overstay_alert?: boolean;
  overstay_margin_min?: number;
  // OPT-01 : relance du destinataire d'un colis non retiré, en heures (0 = aucune).
  parcel_reminder_hours?: number;
  // V2 point 11 : adresse de l'accueil, en copie des avis de colis.
  reception_email?: string | null;
  // OPT-02 : présence des employés par QR personnel (désactivée par défaut).
  employee_presence?: boolean;
}
// Registre d'un site (REC-01) : une ligne par visiteur d'une visite du jour ; visit_id pour l'entité courante seulement.
export interface RegistryRow {
  // Attendue, plage passée, à l'heure du serveur (« En retard », point 21 du 27/11).
  late?: boolean;
  tenant: string;
  own: boolean;
  visit_id: string | null;
  participation_id: string | null;
  check_in_id: string | null;
  // Photo consentie du passage (KIO-11), visible de la réception seulement.
  photo?: boolean;
  visitor: string;
  company: string | null;
  host: string;
  visitor_type: string;
  status: "expected" | "arrived" | "left" | "cancelled" | "no_show" | "pending_approval";
  participants: number;
  people: number;
  scheduled_at: string;
  arrived_at: string | null;
  left_at: string | null;
  origin: string | null;
  departure_origin?: string | null;
  duration_min?: number;
  // V2-13 : numéro de badge saisi par l'accueil (mode « numéro »).
  badge_number?: string | null;
}
// Règlement à présenter au poste d'accueil (REC-04, Q-L2-3), texte déjà assaini par le serveur.
export interface DeskPolicy {
  id: string;
  version: number;
  kind: string;
  title: string;
  html: string;
}
export interface DeskField {
  key: string;
  kind: "text" | "list" | "boolean" | "date";
  required: boolean;
  standard: boolean;
  label_i18n: Translations;
  options: { value: string; label_i18n: Translations }[];
}
export interface DeskVisitorType {
  public_id: string;
  key: string;
  name_i18n: Translations;
  group_visit: boolean;
  fields: DeskField[];
}
// Présents d'un site (REC-02) ; check_in_id pour l'entité courante seulement.
export interface PresenceRow {
  tenant: string;
  own: boolean;
  check_in_id: string | null;
  visitor: string;
  company: string | null;
  host: string;
  visitor_type: string;
  participants: number;
  people: number;
  origin: string;
  arrived_at: string;
  badge: BadgeState | null;
  // V2-13 : numéro de badge saisi par l'accueil (mode « numéro »), et doublon parmi les présents du site.
  badge_number?: string | null;
  badge_duplicate?: boolean;
  wifi: { delivery: "email" | "screen" | null; sent: boolean; displayable: boolean } | null;
}
// Accès Wi-Fi affiché à l'écran pour un visiteur sans adresse e-mail (NOT-03, Q-L2-4).
export interface WifiDisplay {
  ssid: string;
  password: string;
  qr: string;
  valid_until: string;
  auth?: "wpa" | "voucher";
}
// Badge d'un passage (REC-05/06) ; simulated : émis par le simulateur, jamais un badge réel.
export interface BadgeState {
  state: "pending" | "issued" | "deactivating" | "deactivated" | "failed";
  // V2-13 : émission annulée au passage en mode « numéro », jamais faite (rien d'émis ni de désactivé).
  cancelled?: boolean;
  simulated: boolean;
  mode: "simulated" | "unverified" | "real";
  alert: boolean;
  profile: string | null;
  valid_until: string | null;
}
export interface PresenceData {
  sites: { public_id: string; name: string }[];
  // V2-13 : réglage « Badges » de l'entité courante.
  badge_mode?: BadgeMode;
  // shared : site de plusieurs entités (V2-13, décision d'Axionyx du 03/12 00h47).
  site?: { public_id: string; name: string; time_zone: string; shared?: boolean };
  tenants?: string[];
  total?: number;
  generated_at?: string;
  badge_alerts?: number;
  kiosks_offline?: { name: string; since: string }[];
  rows: PresenceRow[];
}
// Liste d'urgence et évacuation (URG-01 à 04).
export interface EvacuationStatus {
  public_id: string;
  drill: boolean;
  started_at: string;
  ended_at: string | null;
  triggered_by: string | null;
  tenant_name: string;
  // SMS d'évacuation (URG-07) : envoyé une fois, à cette heure, à ce nombre de présents.
  sms_sent_at?: string | null;
  sms_count?: number | null;
  sms?: Record<string, number>;
}
export interface EmergencyRow {
  tenant: string;
  check_in_id: string;
  visitor: string;
  company: string | null;
  host: string | null;
  // Numéro de la VISITE (saisi à la borne ou donné par le lien), masqué (décision 23h18).
  phone_masked?: string | null;
  phone_source?: "kiosk" | "link" | null;
  // OPT-02 : employé présent (pointage), ou employé déclaré sur le site (V2-1, sans heure d'arrivée), sans hôte.
  employee?: boolean;
  participants: number;
  people: number;
  arrived_at: string | null;
  left_at: string | null;
  // V2-13 : numéro de badge saisi par l'accueil (mode « numéro »).
  badge_number?: string | null;
  mark: {
    point: string | null;
    point_name: string | null;
    marked_at: string;
    marked_by: string | null;
  } | null;
}
export interface EmergencyData {
  sites: { public_id: string; name: string }[];
  site?: {
    public_id: string;
    name: string;
    time_zone: string;
    assembly_points: { key: string; name: string }[];
    entrances?: { key: string; name: string }[];
  };
  evacuation?: EvacuationStatus | null;
  // URG-07 : SMS d'évacuation proposé seulement si la passerelle SMS est reliée.
  sms_available?: boolean;
  sms_simulated?: boolean;
  // Démonstration : SMS remis par e-mail, et texte du SMS d'évacuation pour l'aperçu.
  sms_demo_email?: boolean;
  sms_demo_preview?: string;
  // Dernière évacuation terminée (7 jours), pour son rapport (URG-06).
  last_ended?: { public_id: string; drill: boolean; ended_at: string } | null;
  counts?: { total: number; safe: number; missing: number; left: number };
  server_time?: string;
  rows: EmergencyRow[];
}
// Appel nominal (URG-03).
export interface RollCallRow {
  tenant: string;
  check_in_id: string;
  visitor: string;
  company: string | null;
  host: string | null;
  // OPT-02 : employé présent (pointage), sans hôte.
  employee?: boolean;
  participants: number;
  people: number;
  left_at: string | null;
  // V2-13 : numéro de badge saisi par l'accueil (mode « numéro »).
  badge_number?: string | null;
  mark: {
    point: string | null;
    point_name: string | null;
    marked_at: string;
    marked_by: string | null;
  } | null;
}
export interface RollCallData {
  evacuation: EvacuationStatus;
  site: { name: string; time_zone: string; assembly_points: { key: string; name: string }[] };
  counts: { total: number; safe: number; missing: number };
  rows: RollCallRow[];
}
export interface RegistryData {
  sites: { public_id: string; name: string }[];
  site?: {
    public_id: string;
    name: string;
    time_zone: string;
    shared: boolean;
    entrances?: { key: string; name: string }[];
  };
  date?: string;
  today?: boolean;
  shared_hidden?: boolean;
  auto_departures_yesterday?: number;
  server_time?: string;
  tenants?: string[];
  hosts?: string[];
  total?: number;
  page?: number;
  more?: boolean;
  rows: RegistryRow[];
}
// Fiche du carnet d'adresses (VIS-10) : carnet personnel de l'hôte (« private ») ou partagé par l'entité.
export interface VisitorBookRow {
  public_id: string;
  // V2-4 : civilité (ms, mr) ou vide.
  salutation?: string | null;
  first_name: string | null;
  last_name: string;
  company: string | null;
  // Point 2 de la fiche V2 : fonction, si l'entité l'a saisie.
  job_title?: string | null;
  possible_duplicate?: boolean;
  email: string | null;
  phone: string | null;
  book: "private" | "shared";
  owner: string | null;
  // ADM-13 : langue mémorisée du contact.
  locale?: string | null;
  // Accord SMS durable (rappels des visites suivantes), date ; retirable par l'accueil (décision 21h33).
  sms_consent_at?: string | null;
  sms_consent_active?: boolean;
  // Téléphone de la FICHE (back-office), masqué ; accords SMS par usage et état d'un retrait (décisions du 02/12).
  phone_masked?: string | null;
  can_edit_phone?: boolean;
  sms?: {
    reminders_at: string | null;
    withdrawn_at: string | null;
    visits: { date: string; scope: "wifi" | "visit" }[];
  };
}
export interface HostRow {
  login: string;
  name: string | null;
  department: string | null;
  known?: boolean;
}
export interface AttachmentInfo {
  filename: string;
  content_type: string;
  byte_size: number;
}
export interface SiteRow {
  public_id: string;
  name: string;
  address: string | null;
  time_zone: string;
  auto_checkout_at: string | null;
  shared: boolean;
  managed: boolean;
  default_site: boolean;
}
export interface AssemblyPoint {
  key: string;
  name_i18n: Translations;
}
// Entrée du bâtiment (ADM-16).
export interface Entrance {
  key: string;
  name_i18n: Translations;
  waiting_area_i18n?: Translations;
  // Éditeur riche (V2 point 15) : lieu d'attente en document SeuilDoc par langue (texte d'avant converti à la lecture).
  waiting_area_doc_i18n?: Record<string, RichDoc | null>;
  notify_emails?: string[];
}
export interface SiteDetail extends SiteRow {
  entrances?: Entrance[];
  assembly_points: AssemblyPoint[];
  settings: SiteSettingsData;
  wifi: {
    ssid: string | null;
    passphrase_set: boolean;
    passphrase_updated_at: string | null;
    passphrase_today: boolean;
  };
  hosts: HostRow[];
  kiosks_count: number;
  plans: Record<"access_plan" | "parking_plan", AttachmentInfo | null>;
  theme: KioskThemeData;
}
export interface FormFieldOption {
  value: string;
  label_i18n: Translations;
}
export interface FormFieldRow {
  key: string;
  label_i18n: Translations;
  kind: "text" | "list" | "boolean" | "date";
  requirement: "required" | "optional" | "hidden";
  position: number;
  options: FormFieldOption[];
  standard: boolean;
}
export interface DocumentRequest {
  key: string;
  label_i18n: Translations;
  required: boolean;
}
export interface VisitorTypeRow {
  public_id: string;
  key: string;
  name: string;
  name_i18n: Translations;
  // Parcours servi à la tablette (V2-14) : écrans dans l'ordre et nombre d'aiguillages ; il se règle dans le Studio.
  journey_summary: string[];
  branches: number;
  send_wifi: boolean;
  requires_approval?: boolean;
  send_policy: boolean;
  send_safety_docs?: boolean;
  group_visit: boolean;
  access_profile: string | null;
  print_label: boolean;
  // Modèle d'étiquette (REC-10) : champs dans l'ordre (le standard si le type n'en a pas).
  label_fields?: string[];
  label_custom?: boolean;
  // Sites dont le logo du thème (SVG) ne s'imprime pas sur l'étiquette.
  label_logo_unprinted?: string[];
  announce_default: boolean;
  position: number;
  fields_count: number;
  task_templates?: TaskTemplate[];
  // Consignes de sécurité (KIO-12).
  safety_text_i18n?: Translations;
  // Éditeur riche (V2 point 15) : consignes de sécurité, document SeuilDoc par langue.
  safety_doc?: Record<string, RichDoc | null>;
  safety_frequency?: "every" | "first";
  safety_video?: { size: number } | null;
  // Questionnaire de pré-visite et documents demandés (VIS-13).
  questionnaire?: boolean;
  document_requests?: DocumentRequest[];
  form_fields?: FormFieldRow[];
}
export interface PolicyRow {
  public_id: string;
  kind: "internal" | "safety" | "privacy";
  version: number;
  active: boolean;
  title: string;
  validity_days: number;
  signatures_count: number;
  document: string | null;
  created_at?: string;
  title_i18n?: Translations;
  body_i18n?: Translations;
  body_format?: "markdown" | "rt1";
  body_doc?: Record<string, RichDoc>;
  preview?: Translations;
  latest?: { public_id: string; version: number; active: boolean };
  superseded?: boolean;
  in_force?: boolean;
  revision?: string;
  published?: boolean;
  versions?: {
    public_id: string;
    version: number;
    active: boolean;
    signatures_count: number;
    created_at: string;
  }[];
}
export interface VisitRow {
  public_id: string;
  scheduled_at: string;
  duration_min: number;
  status: "expected" | "arrived" | "left" | "cancelled" | "no_show";
  // Attendue, plage passée, à l'heure du serveur (« En retard », point 21 du 27/11).
  late?: boolean;
  site: string;
  time_zone: string;
  host: string;
  visitor_type: string;
  participants_count: number;
  // Numéro de la VISITE (saisi à la borne ou donné par le lien), masqué (décision 23h18).
  visitors: {
    name: string;
    company: string | null;
    status: string;
    phone_masked?: string | null;
    phone_source?: "kiosk" | "link" | null;
  }[];
  purpose?: string | null;
}
export interface VisitFormData {
  sites: { public_id: string; name: string; time_zone: string; default: boolean }[];
  visitor_types: {
    public_id: string;
    name: string;
    group_visit: boolean;
    announce_default: boolean;
    requires_approval?: boolean;
  }[];
  // VIS-16 : au moins un approbateur de l'utilisateur (hôte) a une adresse e-mail.
  approvers_reachable?: boolean;
  // Aucun type de visiteur (installation neuve) : lien vers l'écran des types pour qui peut les gérer.
  visitor_types_manageable?: boolean;
  host_choice: boolean;
  // Assistant (NOT-05) : hôtes qui lui ont délégué.
  delegators?: { login: string; name: string }[];
  me: { login: string; name: string };
  // ADM-13 : langues proposées pour le visiteur et langue de l'entité (défaut sans langue mémorisée).
  locales?: string[];
  default_locale?: string;
  // Heure du serveur à la lecture : le jour « passé » se juge d'après elle, jamais d'après l'horloge du poste.
  server_time?: string;
}
// Détail d'une visite (VIS-08, NOT-02) : droits calculés par le serveur avec les mêmes règles que l'API.
export interface VisitDetail extends VisitRow {
  // V2-13 : numéros de badge des visiteurs présents (mode « numéro », poste d'accueil seulement).
  badges?: { check_in_id: string; name: string; badge_number: string | null }[];
  // ADM-13 : langue de chaque visiteur (participation) et langues proposées.
  languages?: { participation: string; name: string; locale: string }[];
  locales?: string[];
  purpose: string | null;
  own: boolean;
  host_login: string;
  series: boolean;
  can_change: boolean;
  can_invite: boolean;
  // Questionnaire de pré-visite et documents par visiteur (VIS-13).
  questionnaires?: {
    visitor: string;
    submitted_at: string | null;
    answers: { label: string; value: string | boolean }[];
    documents: { id: string; label: string; size: number; uploaded_at: string }[];
  }[];
  host_choice: boolean;
  // Liens du visiteur que l'acteur peut créer depuis la fiche : participation par son identifiant
  // public, finalités qui s'appliquent.
  visitor_links?: { participation: string; name: string; purposes: VisitorLinkPurpose[] }[];
  // Heure du serveur à la lecture : jour « passé » d'une modification, jamais d'après l'horloge du poste.
  server_time?: string;
  // tp-m1 : au-delà de cette avance sur « maintenant », le serveur refuse de déplacer la visite dans le passé.
  past_tolerance_min?: number;
}
export type VisitorLinkPurpose = "sign" | "questionnaire" | "cancel" | "sms";
export interface VisitorLinkIssued {
  url: string;
  purpose: VisitorLinkPurpose;
  expires_at: string;
  uses: number;
  reused: boolean;
  renewed: boolean;
}
export interface VisitorDraft {
  public_id?: string;
  // V2-4 : civilité (ms, mr) ou vide, jamais devinée.
  salutation?: string;
  first_name: string;
  last_name: string;
  company: string;
  email: string;
  phone: string;
  // ADM-13 : langue du visiteur (invitation, rappel, modification, annulation, lien, Wi-Fi).
  locale?: string;
  // Langue choisie à l'écran ou reprise du carnet : envoyée ; sinon le serveur reprend celle mémorisée du contact
  // rapproché (même e-mail), sinon celle de l'entité.
  locale_set?: boolean;
}
// Rôles de l'entité (ADM-09).
export interface RolesState {
  roles: {
    key: string;
    name: string;
    name_i18n: Translations;
    built_in: boolean;
    permissions: string[];
    users_count: number;
    // VIS-16 : rôle d'approbation sans aucun membre joignable par e-mail.
    approvers_unreachable?: boolean;
  }[];
  assignments: {
    user: {
      public_id: string;
      login: string;
      name: string;
      active: boolean;
      locked: boolean;
      two_factor_resettable?: boolean;
    };
    roles: { key: string; source: "manual" | "ad_group" | "sso_group"; group: string | null }[];
  }[];
  group_mappings: { public_id: string; group_dn: string; group_dn_display: string | null; role: string }[];
  known_groups: string[];
  permissions: string[];
  grantable: string[];
  me: string;
}
// Journal d'audit (ADM-10) : jamais d'identifiant séquentiel.
export interface AuditLogData {
  per_page: number;
  events: {
    occurred_at: string;
    actor: string | null;
    action: string;
    subject_type: string | null;
    before: Record<string, unknown> | null;
    after: Record<string, unknown> | null;
    // Clé d'un champ de formulaire ou d'un type citée, nommée par le serveur (robot du 28/11).
    key_labels?: Record<string, string>;
    // Clés propres à l'entité citées comme valeur (rôle, demande de document, point, tâche), nommées par le serveur.
    value_names?: Record<string, Record<string, string>>;
  }[];
  more: boolean;
  actions: string[];
  exportable: boolean;
  site_names?: Record<string, string>;
  visitor_type_names?: Record<string, string>;
  // Jeu de démonstration recalé : gel d'origine et dernier recalage (ISO 8601).
  demo_restored?: { from: string; to: string };
}
// Liste de surveillance (SEC-01) : réservée à watchlist.manage.
export interface WatchlistEntryRow {
  public_id: string;
  first_name: string | null;
  last_name: string;
  company: string | null;
  kind: "banned" | "vip";
  reason: string | null;
  reviewed_at: string | null;
  created_at: string;
  due: boolean;
}
export interface WatchlistData {
  entries: WatchlistEntryRow[];
  due: number;
  kinds: ("banned" | "vip")[];
}
// Proposition « Corrections du visiteur » de la borne (point 2 de la fiche V2) : avant → après, champ par champ ; le
// téléphone arrive masqué (masked) pour qui ne peut pas le modifier.
export interface VisitorCorrectionRow {
  public_id: string;
  created_at: string;
  visitor: { public_id: string; name: string };
  changes: {
    key: string;
    before: string | null;
    after: string | null;
    masked?: boolean;
    // « Appliquer » écrira-t-il cette ligne ? Sinon, pourquoi (décidé par le serveur).
    applicable: boolean;
    reason: "phone_not_allowed" | "other_record" | null;
  }[];
}
// Alerte de la liste de surveillance (SEC-02).
export interface WatchlistAlertRow {
  public_id: string;
  state: "open" | "cleared" | "confirmed";
  trigger: "visit" | "arrival";
  match: "strict" | "approximate" | "uncheckable";
  score: number;
  kind: "banned" | "vip";
  created_at: string;
  entry: { public_id: string; name: string; company: string | null; reason: string | null } | null;
  // SEC-04 : correspondance sur la liste partagée d'une autre entité du site (son nom seul, jamais l'entrée).
  shared_from?: string | null;
  visitor: { name: string; company: string | null } | null;
  // Point 2 de la fiche V2 (B2) : sur la fiche du contact, ou sur ce qui a été déclaré à la borne ; null avant ce lot.
  matched_on?: "card" | "declared" | null;
  declared_company?: string | null;
  visit: { site: string; host: string | null; scheduled_at: string; time_zone: string } | null;
  arrived_at: string | null;
  left_at: string | null;
  handled_by: string | null;
  handled_at: string | null;
}
// Tâche de l'intervenant présentée au poste d'accueil (VIS-11).
export interface DeskTask {
  id: string;
  label: string;
  kind: "checklist" | "ppe";
  required: boolean;
  confirmed: boolean;
}
// Modèle de tâche de l'intervenant d'un type de visiteur (VIS-11).
export interface TaskTemplate {
  label_i18n: Translations;
  kind: "checklist" | "ppe";
  required: boolean;
}
// Textes des e-mails de l'entité (ADM-13).
export interface EmailTemplateItem {
  template: string;
  locale: string;
  subject: string | null;
  intro: string | null;
  outro: string | null;
  attach_plans: boolean;
  attach_policies: boolean;
  body_doc?: RichDoc | null;
}
export interface EmailTemplatesState {
  templates: string[];
  locales: string[];
  variables: string[];
  variables_by_template?: Record<string, string[]>;
  blocks?: Record<string, string[]>;
  defaults?: Record<string, Record<string, RichDoc>>;
  items: EmailTemplateItem[];
}
// Conservation des données (ADM-12).
export interface RetentionState {
  rules: {
    data_type: string;
    days: number;
    min: number;
    max: number;
    effect: "purge" | "review" | "kept";
    last_purge_at: string | null;
  }[];
  preview: {
    visits_deleted: number;
    visits_anonymized: number;
    visitors: number;
    photos: number;
    signature_images: number;
    parcels?: number;
    employee_presences?: number;
    webhook_deliveries?: number;
  };
  // Retour de « Purger maintenant » : demandée et pas encore passée, ou jamais passée.
  purge_requested_at: string | null;
  purge_pending: boolean;
  purge_stalled: boolean;
}
// Personne concernée par une demande d'accès ou d'effacement (RGPD-04).
export interface DataSubjectRow {
  public_id: string;
  name: string;
  company: string | null;
  visits: number;
  last_visit: string | null;
}
// Statistiques de l'entité (STA-01 à 03) : comptes seulement.
// Heures des intervenants par entreprise (STA-05).
export interface ContractorHoursData {
  from: string;
  to: string;
  companies: {
    company: string | null;
    visits: number;
    people: number;
    days: number;
    hours: number;
    open: number;
  }[];
  total_hours: number;
  intact_from: string | null;
}

export interface StatisticsData {
  from: string;
  to: string;
  totals: Record<string, number>;
  rates: { preannounce: number | null; signature: number | null };
  // Affluence (STA-04) : arrivées par heure du site, heure de pointe, durée moyenne en minutes.
  by_hour: number[];
  peak_hour: number | null;
  hours_coverage: number | null;
  average_stay_min: number | null;
  by_day: { day: string; visits: number; arrivals: number }[];
  by_type: { name: string; visits: number; arrivals: number }[];
  by_site: { name: string; visits: number; arrivals: number }[];
  by_host: { name: string; visits: number; arrivals: number }[];
  // Par entité (STA-01) : les entités où l'utilisateur lit les statistiques, l'entité courante marquée.
  by_tenant: { name: string; current: boolean; visits: number; arrivals: number }[];
  sites: { public_id: string; name: string }[];
}
// Invitation Outlook à confirmer (INT-11, VIS-15).
export interface InboundInvitation {
  id: string;
  kind: "request" | "cancel";
  starts_at: string | null;
  duration_min: number | null;
  // Fuseau du site (de la visite liée, sinon du site par défaut de l'entité), jamais celui du navigateur (VIS-15).
  time_zone: string | null;
  subject: string | null;
  location: string | null;
  authenticated: boolean;
  received_at: string;
  visitors: { name: string | null; email: string }[];
  visit: { public_id: string; scheduled_at: string; status: string; time_zone: string } | null;
}

// Connexion unique OIDC de l'entité (INT-09), écran des rôles.
export interface SsoState {
  can_manage: boolean;
  app_url_configured: boolean;
  redirect_uri: string | null;
  saml_acs_url: string | null;
  groups_claims: string[];
  protocols: string[];
  saml_defaults: { groups_attribute: string; login_attribute: string };
  provider: {
    id: string;
    protocol: "oidc" | "saml";
    enabled: boolean;
    saml_sp_entity_id: string | null;
    saml_idp_entity_id: string | null;
    saml_idp_sso_url: string | null;
    saml_certificate: { sha256: string; not_after: string } | null;
    saml_groups_attribute: string | null;
    saml_login_attribute: string | null;
    issuer: string;
    client_id: string;
    groups_claim: string;
    secret_set: boolean;
    metadata_fetched_at: string | null;
    metadata_failed_at: string | null;
    metadata_error: string | null;
    circuit_open: boolean;
    mode: string;
    domains: {
      id: string;
      domain: string;
      verified_at: string | null;
      verified_by: string | null;
      txt_name: string;
      txt_value: string;
    }[];
  } | null;
}
