export interface VisitContext {
  purpose: "sign" | "questionnaire" | "cancel" | "sms";
  expires_at: string;
  tenant: { name: string; colors: { primary?: string } | null; locales: string[] };
  visit: { scheduled_at: string; time_zone: string; site: string; host: string };
  // Règlements encore à signer par ce visiteur (lien « sign », VIS-05) ; HTML assaini par le serveur.
  // ADM-13 : `locale` = langue du texte affiché ; `fallback` = la langue du visiteur n'existe pas pour ce règlement.
  policies: {
    id: string;
    version: number;
    kind: string;
    title: string;
    html: string;
    locale?: string;
    fallback?: boolean;
  }[];
  // Tâches de l'intervenant (VIS-11), confirmables à l'avance par ce lien.
  tasks: { id: string; label: string; kind: string; required: boolean; confirmed: boolean }[];
  // Questionnaire de pré-visite et documents (lien « questionnaire », VIS-13).
  questionnaire: VisitQuestionnaire | null;
  // Signature à l'avance gardée par l'entité (V2 point 7) ; faux : le lien « sign » ne sert qu'aux tâches.
  presign?: boolean;
  // Accord SMS du visiteur (lien « sms », NOT-07).
  sms: VisitSms | null;
  locale: string;
  // ADM-13 : la langue choisie sur la page est gardée pour ce visiteur (lien qui le désigne).
  can_change_locale?: boolean;
}

export interface VisitQuestionnaire {
  fields: {
    key: string;
    kind: "text" | "list" | "boolean" | "date";
    required: boolean;
    label: string;
    options: { value: string; label: string }[];
  }[];
  documents: { key: string; label: string; required: boolean; uploaded: boolean }[];
  answers: Record<string, string | boolean>;
  submitted_at: string | null;
  max_bytes: number;
}

export interface VisitSms {
  opted_in: boolean;
  phone_masked: string | null;
  // P5 (V2 point 9) : un rappel de la veille est-il prévu pour ce visiteur ?
  reminder?: boolean;
  // Accord DURABLE du contact (rappels des visites suivantes, donné à la tablette) : retiré aussi par « Ne plus recevoir ».
  durable?: boolean;
}
