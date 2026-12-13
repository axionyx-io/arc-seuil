import { defineStore } from "pinia";
import { api, ApiError, defaultHeaders } from "@/lib/api";
import type { Greeting, KioskFacts, KioskPolicy, KioskSafety, KioskTask, ReturningCard } from "@/kiosk/types";
import type { IdentityConfirmed } from "@/kiosk/types";
import type { KioskAction, KioskContext, KioskTenant, KioskTheme, KioskVisitorType } from "@/kiosk/types";
import { themeWithAppearance } from "@/kiosk/appearance";
import { legacyJourney, pathFor } from "@/lib/journey";

// État de la tablette : site, entité choisie (accueil partagé, KIO-01), langue (KIO-02), écran courant et
// parcours du type de visiteur (ADM-04), retour automatique à l'accueil après inactivité, données effacées.
// Seul porteur de l'état : jamais de localStorage/sessionStorage (§8.3).
// V2-5 (Axionyx 02/12 : « on enlève le timer … après cinq minutes … sans l'afficher ») : UN seul minuteur invisible de
// 5 min, compté depuis le dernier geste (toucher, défilement, clavier : App.vue) ; plus aucun compte à rebours, ni au
// récapitulatif (KIO-06 : 15 s avant la V2) ni à l'au revoir (5 s) ; KIO-08 passe de 60 s à 5 min.
export const INACTIVITY_SECONDS = 300;
// Point 18 de la V2 : une nouvelle version publiée ne s'applique qu'à une tablette AU REPOS — accueil, aucune entité
// choisie sur un accueil partagé, langue par défaut, aucun toucher depuis ce délai (réponse §8 d'Axionyx) — jamais
// pendant un visiteur. Sinon elle attend le prochain retour au repos.
export const RELEASE_REST_SECONDS = 20;
// Nouvel essai après l'échec du chargement d'une version (fichier ou réseau) : l'ancienne reste affichée (M16).
export const RELEASE_RETRY_SECONDS = 60;
// Le chargement d'un fichier de la nouvelle version (logo, fond) abandonne après ce délai.
const ASSET_TIMEOUT_MS = 15_000;
// Lecture de l'état d'une nouvelle version : au-delà, abandonnée (le drapeau « en cours » ne reste jamais levé ; le
// battement suivant redemande).
export const STATE_TIMEOUT_MS = 15_000;
export const RELEASE_HEADER = "X-Seuil-Release";

// Premier écran de chaque action ; un écran sans composant (lot suivant) rend l'action indisponible.
export const ACTION_SCREENS: Record<KioskAction, string> = {
  announced: "expected",
  returning: "returning",
  unannounced: "type",
  leaving: "departure",
};
// Écrans du parcours réservés aux lots suivants : aucun depuis KIO-11 (la photo n'est proposée que si l'entité l'a
// activée, voir `flow`).
export const SKIPPED_SCREENS: string[] = [];
// Écrans différés jusqu'au refus du serveur : aucun depuis l'audit neutre du 26/11 (règlement et
// consignes n'arrivaient qu'après un 422, avec un message d'erreur). Pour un visiteur sans rendez-vous, la tablette les
// montre à leur place dans le parcours réglé ; le serveur les décide avec la MÊME correspondance forte que l'arrivée
// (nom ET e-mail saisis), jamais depuis le téléphone, 20 par minute et par tablette (révision de la G5 du 13/11, LOW 1,
// acceptée le 27/11). Un refus du serveur rouvre encore l'écran en cause (goToFirstError).
export const DEFERRED_SCREENS: string[] = [];

export type FieldValue = string | boolean;
// Résultat d'une arrivée enregistrée (réponse minimale du serveur, KIO-09).
export interface ArrivalResult {
  check_in: { public_id: string };
  host: { name: string; notified: boolean };
  waiting_area: string | null;
  departure_qr: string;
  // Étiquette à imprimer par AirPrint (REC-07), si le type le prévoit et que l'impression passe par le navigateur.
  label_url?: string | null;
  // Wi-Fi invité (NOT-03) : envoyé par e-mail, ou affiché ici (url interrogée pendant le récapitulatif).
  wifi?: { mode: "email" | "sms" | "sms_simulated" | "sms_demo_email" | "screen"; url: string | null } | null;
  instructions: string | null;
  // Salutation du visiteur (V2-4), dans chaque langue de l'entité.
  greeting?: Greeting | null;
  // Consigne de badge : seulement si l'arrivée porte un badge prévu (étiquette, badge d'accès).
  badge_instructions?: string | null;
  // Mêmes textes en HTML de notre rendu serveur assaini (V2 point 15), seule source des v-html du récapitulatif ; le
  // texte brut reste servi à côté. Au revoir : avec le prénom d'un visiteur identifié.
  badge_instructions_html?: string | null;
  waiting_area_html?: string | null;
  instructions_html?: string | null;
  farewell?: string | null;
  farewell_html?: string | null;
  preview: boolean;
}

export const useKioskStore = defineStore("kiosk", {
  state: () => ({
    context: null as KioskContext | null,
    // Configuration changée côté serveur depuis le chargement (battement) : relue au prochain retour à l'accueil.
    configStale: false,
    // Point 18 : empreinte d'une version dont le chargement a échoué (gardée pour le battement) et heure du dernier essai.
    failedVersion: null as string | null,
    lastRefreshAttemptAt: 0,
    // Point 18 (contrôle de code M1) : un chargement de version en cours ; aucun autre n'est lancé avant sa fin.
    refreshing: false,
    // Décision d'Axionyx (02/12 20h08) : un envoi refusé parce que le parcours a changé ne relit JAMAIS la configuration
    // en plein parcours ; la tablette revient à l'accueil avec cette phrase, et la version s'y applique au repos.
    updatedNotice: false,
    // Chargement forcé de la nouvelle version à l'accueil (après ce refus) : boutons de l'accueil inactifs le temps qu'il
    // dure, toujours rendus à la fin (succès ou échec).
    updating: false,
    // Panneaux ouverts par-dessus l'écran (QR vers le téléphone, confidentialité) : tant qu'il y en a un, la tablette n'est
    // pas au repos, même sans toucher (contrôle de code m1 : un visiteur qui lit ne voit pas le contenu changer).
    openPanels: 0,
    tenantId: null as string | null,
    locale: "fr",
    online: true,
    lastActivityAt: Date.now(),
    screen: "welcome",
    action: null as KioskAction | null,
    typeId: null as string | null,
    step: 0,
    // Écrans disponibles (registre de la coquille) : un écran absent est sauté.
    availableScreens: [] as string[],
    // Saisie du visiteur : vit uniquement ici, effacée à chaque retour à l'accueil (KIO-08).
    values: {} as Record<string, FieldValue>,
    // Hôte choisi : jeton opaque signé (jamais le login), nom affiché.
    host: null as { id: string; name: string } | null,
    participants: null as number | null,
    // NOT-07 : accord du visiteur pour l'accès Wi-Fi par SMS (effacé à chaque retour à l'accueil, KIO-08).
    smsConsent: false,
    // Accord SMS DURABLE (rappels des visites suivantes), case à part (décision 21h33) ; effacé au retour à l'accueil.
    smsReminders: false,
    errors: {} as Record<string, string>,
    submitting: false,
    result: null as ArrivalResult | null,
    // KIO-14 : arrivée faite depuis le téléphone ; la session est consommée, le téléphone n'enregistre plus rien.
    remoteDone: false,
    // Visiteur pré-annoncé (KIO-03) : jeton d'arrivée scellé (QR ou e-mail, V2-3) et hôte.
    arrivalToken: null as string | null,
    announced: null as { host: { name: string }; visitor_type: string } | null,
    // « Je suis déjà venu·e » sans rendez-vous (V2-2) : jeton scellé « returning » ; la fiche est reprise par le serveur.
    returningToken: null as string | null,
    // Revue N6/N7 : refus « autre personne » : fiche montrée oubliée, jeton gardé, renvoi avec new_person ; l'écran
    // Identité le dit (« Complétez vos informations »).
    completeInfo: false,
    // Fiche montrée au « déjà venu » (point 2 de la fiche V2) : vidée au retour à l'accueil (et donc à l'inactivité).
    card: null as ReturningCard | null,
    // Salutation du visiteur identifié (V2-4) : en tête des écrans du parcours, au récapitulatif.
    greeting: null as Greeting | null,
    // Faits du visiteur identifié (lot 14 : returning, policy_due), servis par le serveur, effacés au retour à l'accueil.
    facts: null as KioskFacts | null,
    // Type de la visite annoncée quand il n'est pas à l'accueil (retiré, pas encore publié), joint par le serveur.
    unlistedType: null as KioskVisitorType | null,
    // Règlements à signer (KIO-05) et signature au doigt (PNG en data URL), envoyés avec l'arrivée.
    policies: null as KioskPolicy[] | null,
    signature: null as string | null,
    // Tâches de l'intervenant (VIS-11) à confirmer, et celles cochées (envoyées avec l'arrivée).
    tasks: null as KioskTask[] | null,
    confirmedTasks: [] as string[],
    // Consignes de sécurité dues (KIO-12) et vues jusqu'au bout, déclaré avec l'arrivée.
    safety: null as KioskSafety | null,
    safetyViewed: false,
    // Écrans différés rouverts par un refus du serveur (DEFERRED_SCREENS).
    unlocked: [] as string[],
    // Règlement dû (fait policy_due, Q3 / KIO-05) : le serveur l'a exigé alors que le chemin l'évitait ; le chemin
    // rejoué le remet alors avant le récapitulatif, comme côté serveur (Journey::Path). Effacé au retour à l'accueil.
    policyDue: false,
    // Écran où un refus du serveur a ramené le visiteur : une fois corrigé, l'arrivée repart aussitôt, avec tout ce qui
    // a déjà été fait (photo prise, consignes vues, tâches cochées), sans repasser par les écrans suivants.
    resumeFrom: null as string | null,
    // Photo du visiteur (KIO-11) : JPEG en data URL, seulement après son consentement explicite.
    photo: null as string | null,
    photoConsent: false,
    // Époque de la saisie : incrémentée à chaque retour à l'accueil ; une réponse arrivée après coup est ignorée
    // (relecture PC2), pour qu'elle ne réécrive pas l'état effacé.
    epoch: 0,
  }),
  getters: {
    tenants: (s) => s.context?.tenants ?? [],
    tenant: (s): KioskTenant | null => s.context?.tenants.find((t) => t.public_id === s.tenantId) ?? null,
    sharedReception: (s) => (s.context?.tenants.length ?? 0) > 1,
    preview: (s) => s.context?.preview ?? null,
    remote: (s) => s.context?.remote ?? null,
    // Thème servi, remplacé par la mise en page publiée quand elle existe (part « appearance », V2-17).
    theme(): KioskTheme | null {
      return this.tenant ? themeWithAppearance(this.tenant.theme, this.tenant.appearance) : null;
    },
    visitorTypes(): KioskVisitorType[] {
      return this.tenant?.visitor_types ?? [];
    },
    visitorType(): KioskVisitorType | null {
      const listed = this.visitorTypes.find((t) => t.public_id === this.typeId);
      return listed ?? (this.unlistedType?.public_id === this.typeId ? this.unlistedType : null);
    },
    // Saisie de la personne elle-même (revue N5/N6) : fiche montrée, puis prénom ET nom tous deux changés = une autre
    // personne ; les valeurs préremplies de la fiche restées telles quelles ne lui appartiennent pas (le serveur les
    // retire aussi) et ne servent ni au salut ni à rien d'autre composé ici.
    ownValues(): Record<string, FieldValue> {
      const card = this.card;
      if (!card) return this.values;
      const text = (value: unknown) => `${value ?? ""}`.trim();
      // Au plus près de Visitor.normalize_name (serveur) : forme compatible, accents retirés des lettres LATINES seulement
      // (« Hélène » = « helene », mais « й » ≠ « и »), sans casse, ponctuation et espaces réduits à un espace.
      const name = (value: unknown) =>
        text(value)
          .normalize("NFKC")
          .normalize("NFD")
          .replace(/(\p{Script=Latin})\p{M}+/gu, "$1")
          .normalize("NFC")
          .toLowerCase()
          .replace(/[^\p{L}\p{M}\p{N}]+/gu, " ")
          .trim();
      const shown = (key: string) => card.fields.find((f) => f.key === key)?.value;
      const other = ["first_name", "last_name"].every((key) => name(this.values[key]) !== name(shown(key)));
      if (!other) return this.values;
      return Object.fromEntries(
        Object.entries(this.values).filter(([key, value]) => {
          const field = card.fields.find((f) => f.key === key);
          return !(field?.value != null && text(value) === field.value);
        }),
      );
    },
    // Revue N7/m2 : après un refus « autre personne », chaque envoi qui porte le jeton (règlements, consignes, arrivée) dit
    // new_person : la fiche montrée reste contrôlée mais ne dispense plus de rien.
    newPerson(): boolean {
      return this.completeInfo && this.returningToken !== null;
    },
    // « Bonjour Madame Exempla » dans la langue choisie (V2-4) ; null avant toute identification.
    greetingHello(): string | null {
      // « Déjà venu·e » (E-1, geste du 07/12) : la salutation de la fiche confirmée ne vaut que tant que l'identité n'est
      // pas retapée ; après l'arrivée, elle vient du passage enregistré (réponse du serveur, absente si le jeton a été
      // retiré), jamais de la fiche du jeton. Civilité changée sur la fiche montrée (geste 7 de la revue de code du 13/12) : plus de
      // « Bonjour Madame … » d'après la fiche ; l'arrivée rend la salutation du passage, avec la civilité choisie.
      if (this.action === "returning" && (this.result || this.identityRetyped || this.salutationChanged))
        return this.result?.greeting?.[this.locale]?.hello ?? null;
      const greeting = this.result?.greeting ?? this.greeting;
      return greeting?.[this.locale]?.hello ?? null;
    },
    // Fiche montrée et civilité choisie différente de la sienne (une civilité effacée garde celle de la fiche, comme au
    // serveur : la saisie vide n'est pas déclarée).
    salutationChanged(): boolean {
      if (!this.card) return false;
      const shown = `${this.card.fields.find((f) => f.key === "salutation")?.value ?? ""}`.trim();
      const typed = `${this.values.salutation ?? ""}`.trim();
      return typed !== "" && typed !== shown;
    },
    // Écran Identité rouvert à un « déjà venu » et nom, prénom ou e-mail tapés ; ou fiche montrée et nom, prénom ou
    // e-mail changés (point 2 de la fiche V2 ; le serveur tranche avec sa propre règle, ReturningIdentity).
    identityRetyped(): boolean {
      if (this.card) {
        const shown = (key: string) =>
          `${this.card?.fields.find((f) => f.key === key)?.value ?? ""}`.trim().toLowerCase();
        const typed = (key: string) => `${this.values[key] ?? ""}`.trim().toLowerCase();
        if (["first_name", "last_name"].some((key) => typed(key) !== "" && typed(key) !== shown(key)))
          return true;
        if (typed("email") !== "") return true;
      }
      return (
        this.unlocked.includes("identity") &&
        ["first_name", "last_name", "email"].some((key) => {
          const value = this.values[key];
          return typeof value === "string" && value.trim() !== "";
        })
      );
    },
    // Écrans du parcours du type choisi (V2-14, E5) : chemin du parcours servi (`journey`, repli sur flow + flow_rules
    // repris tels quels) joué avec les réponses et les faits connus ; les règles « sauter si » (ADM-14) sont des
    // aiguillages du graphe, placés après le formulaire, donc l'index des écrans déjà parcourus ne bouge pas quand une
    // réponse change. Puis les filtres de la tablette, inchangés : pré-annoncé, écrans réservés, photo de l'entité,
    // écrans différés, écrans absents, formulaire sans champ personnalisé (équivalence : kiosk_flow.spec.ts).
    flow(): string[] {
      const type = this.visitorType;
      if (!type) return [];
      // Pré-annoncé : identité, hôte et formulaire sont connus ; restent règlement et récapitulatif (§4.4).
      const announced = this.action === "announced";
      // Déjà venu·e sans rendez-vous (V2-2) : l'identité est reprise de la fiche, son écran n'est montré que si le serveur
      // la refuse (champ devenu obligatoire depuis : goToFirstError le rouvre). Visite de groupe (point 2, réel de la revue de code du
      // 12/12) : l'écran reste à sa place pour le seul nombre de participants (FieldsScreen, participantsOnly), que la
      // fiche ne connaît pas ; sinon le serveur le refusait à l'envoi et l'écran revenait avec « Champ à remplir ».
      const returning = this.action === "returning";
      const groupSize = returning && type.group_visit === true;
      const document = type.journey ?? legacyJourney(type.flow, type.flow_rules ?? []);
      const path = pathFor(document, {
        answers: this.values,
        facts: {
          announced,
          returning: this.facts?.returning === true,
          photo_enabled: this.tenant?.photo_enabled === true,
          locale: this.locale,
          policy_due: this.policyDue || this.facts?.policy_due === true,
        },
      });
      return path.filter(
        (s) =>
          (!announced || ["policy", "tasks", "safety", "summary"].includes(s)) &&
          (!returning || s !== "identity" || groupSize || this.unlocked.includes("identity")) &&
          !SKIPPED_SCREENS.includes(s) &&
          (s !== "photo" || this.tenant?.photo_enabled === true) &&
          (announced || !DEFERRED_SCREENS.includes(s) || this.unlocked.includes(s)) &&
          (this.availableScreens.length === 0 || this.availableScreens.includes(s)) &&
          (s !== "form" || type.fields.some((f) => !f.standard)),
      );
    },
    // Visiteur en cours (point 18) : hors de l'accueil, ou entité choisie sur un accueil partagé, ou langue changée.
    // Remonté par le battement, sans aucune donnée du visiteur.
    inJourney(): boolean {
      if (this.screen !== "welcome") return true;
      const implicit =
        this.context && this.context.tenants.length === 1 ? this.context.tenants[0].public_id : null;
      return this.tenantId !== implicit || this.locale !== (this.context?.locale ?? "fr");
    },
    // Tablette UTILISÉE, remontée par le battement (V2-18 P6) : un parcours, un envoi en cours, ou un panneau ouvert sur
    // l'accueil (QR « Continuer sur mon téléphone », confidentialité), comme le repos les compte déjà (base+1 « QR busy »).
    inUse(): boolean {
      return this.inJourney || this.submitting || this.openPanels > 0;
    },
    secondsUntilReset: (s) =>
      Math.max(0, INACTIVITY_SECONDS - Math.floor((Date.now() - s.lastActivityAt) / 1000)),
  },
  actions: {
    boot(context: KioskContext) {
      this.context = context;
      this.locale = context.locale;
      this.reset();
    },
    chooseTenant(publicId: string) {
      const tenant = this.context?.tenants.find((t) => t.public_id === publicId);
      if (!tenant) throw new Error("entité inconnue pour ce site");
      this.tenantId = tenant.public_id;
      if (!tenant.locales.includes(this.locale)) this.locale = tenant.default_locale;
      this.syncRelease();
      this.touch();
    },
    setLocale(locale: string) {
      this.locale = locale;
      this.touch();
    },
    // Accueil → action. Un visiteur sans rendez-vous choisit son type, sauf s'il n'y en a qu'un.
    chooseAction(action: KioskAction) {
      if (!this.tenant) throw new Error("entité non choisie");
      if (action === "unannounced" && this.tenant.expected_only && !this.preview)
        throw new Error("visiteurs attendus uniquement");
      this.action = action;
      this.screen = ACTION_SCREENS[action];
      if (action === "unannounced" && this.visitorTypes.length === 1)
        this.chooseType(this.visitorTypes[0].public_id);
      this.touch();
    },
    chooseType(publicId: string) {
      if (!this.visitorTypes.some((t) => t.public_id === publicId)) throw new Error("type inconnu");
      this.typeId = publicId;
      this.step = 0;
      this.screen = this.flow[0] ?? "welcome";
      this.touch();
    },
    // Écran suivant du parcours ; après le dernier, retour à l'accueil.
    next() {
      if (this.step + 1 < this.flow.length) {
        this.step += 1;
        this.screen = this.flow[this.step];
      } else {
        this.reset();
      }
      this.touch();
    },
    back() {
      if (this.action === "returning" && (this.screen === "type" || this.step === 0)) {
        this.home();
      } else if (this.action === "announced" && this.screen !== "expected") {
        this.home();
        this.chooseAction("announced");
      } else if (this.screen !== "type" && this.screen !== "expected" && this.step > 0) {
        this.step -= 1;
        this.screen = this.flow[this.step];
      } else if (
        this.screen !== "type" &&
        (this.action === "unannounced" || this.action === "returning") &&
        this.visitorTypes.length > 1
      ) {
        this.screen = "type";
      } else {
        this.home();
      }
      this.touch();
    },
    // Retour à l'écran d'accueil de l'entité choisie, sans rien garder de la saisie.
    home() {
      this.epoch += 1;
      this.updatedNotice = false;
      this.screen = "welcome";
      this.action = null;
      this.typeId = null;
      this.step = 0;
      this.values = {};
      this.host = null;
      this.participants = null;
      this.smsConsent = false;
      this.smsReminders = false;
      this.errors = {};
      this.submitting = false;
      this.result = null;
      this.arrivalToken = null;
      this.announced = null;
      this.returningToken = null;
      this.completeInfo = false;
      this.card = null;
      this.greeting = null;
      this.facts = null;
      this.unlistedType = null;
      this.policies = null;
      this.signature = null;
      this.tasks = null;
      this.confirmedTasks = [];
      this.safety = null;
      this.safetyViewed = false;
      this.unlocked = [];
      this.policyDue = false;
      this.resumeFrom = null;
      this.photo = null;
      this.photoConsent = false;
      // Point 18 : une version en attente ne s'applique plus ici (un visiteur vient de finir, un autre peut arriver) mais
      // au repos (applyIfAtRest, appelé chaque seconde par App.vue).
      // Accueil remonté en haut (audit neutre du 26/11 : après le retour automatique, titre et langues hors champ).
      if (typeof window !== "undefined") window.scrollTo?.({ top: 0, left: 0 });
      this.touch();
    },
    // Tâches encore à confirmer pour ce visiteur (vide si tout est confirmé ou si le type n'en a pas).
    async loadTasks(): Promise<KioskTask[]> {
      if (!this.tenant) return [];
      const body =
        this.action === "announced"
          ? { tenant: this.tenant.public_id, token: this.arrivalToken, locale: this.locale }
          : { tenant: this.tenant.public_id, visitor_type: this.visitorType?.public_id, locale: this.locale };
      const epoch = this.epoch;
      const tasks = (
        await api<{ tasks: KioskTask[] }>("/kiosk/tasks", { method: "POST", body: JSON.stringify(body) })
      ).tasks;
      if (epoch !== this.epoch) return [];
      this.tasks = tasks;
      return tasks;
    },
    toggleTask(id: string) {
      this.confirmedTasks = this.confirmedTasks.includes(id)
        ? this.confirmedTasks.filter((t) => t !== id)
        : [...this.confirmedTasks, id];
      const { tasks: _ignored, ...rest } = this.errors;
      void _ignored;
      this.errors = rest;
      this.touch();
    },
    // Consignes de sécurité dues pour ce visiteur (null si rien n'est à montrer, KIO-12).
    async loadSafety(): Promise<KioskSafety | null> {
      if (!this.tenant) return null;
      const body =
        this.action === "announced"
          ? { tenant: this.tenant.public_id, token: this.arrivalToken, locale: this.locale }
          : {
              tenant: this.tenant.public_id,
              visitor_type: this.visitorType?.public_id,
              identity: this.walkInIdentity(),
              returning: this.returningToken ?? undefined,
              new_person: this.newPerson || undefined,
              locale: this.locale,
            };
      const epoch = this.epoch;
      const result = await api<{
        due: boolean;
        text?: string | null;
        html?: string | null;
        video?: string | null;
      }>("/kiosk/safety", {
        method: "POST",
        body: JSON.stringify(body),
      });
      if (epoch !== this.epoch) return null;
      // html : consignes en HTML de notre rendu serveur assaini (V2 point 15), seule source du v-html de l'écran.
      this.safety = result.due
        ? { text: result.text ?? null, html: result.html ?? null, video: result.video ?? null }
        : null;
      return this.safety;
    },
    // Identité saisie (sans rendez-vous) : même correspondance forte que l'arrivée (nom ET e-mail), jamais d'autre champ.
    walkInIdentity() {
      const pick = (key: string) =>
        typeof this.values[key] === "string" ? (this.values[key] as string) : "";
      return { first_name: pick("first_name"), last_name: pick("last_name"), email: pick("email") };
    },
    // Passage déjà ouvert à ce nom : même message que le refus final ; vrai si l'on peut continuer (204, ou réseau coupé :
    // l'arrivée refera le contrôle et le refusera de toute façon).
    async presenceCheck(): Promise<boolean> {
      if (!this.tenant || this.returningToken) return true; // déjà venu·e : l'arrivée refera le contrôle
      const pick = (key: string) =>
        typeof this.values[key] === "string" ? (this.values[key] as string) : "";
      try {
        const epoch = this.epoch;
        const answer = await api<{ facts?: KioskFacts } | null>("/kiosk/presence_check", {
          method: "POST",
          body: JSON.stringify({
            tenant: this.tenant.public_id,
            visitor_type: this.typeId,
            identity: { ...this.walkInIdentity(), company: pick("company") },
            locale: this.locale,
          }),
        });
        if (epoch === this.epoch && answer?.facts) this.facts = answer.facts;
        return true;
      } catch (e) {
        if (e instanceof ApiError && (e.payload as { error?: string } | null)?.error === "already_present") {
          this.errors = { _base: "already_present" };
          return false;
        }
        return true;
      }
    },
    // Règlements encore à signer pour ce visiteur (vide si ses signatures sont valables).
    async loadPolicies(): Promise<KioskPolicy[]> {
      if (!this.tenant) return [];
      const body =
        this.action === "announced"
          ? { tenant: this.tenant.public_id, token: this.arrivalToken, locale: this.locale }
          : {
              tenant: this.tenant.public_id,
              visitor_type: this.typeId,
              identity: this.walkInIdentity(),
              answers: this.values,
              returning: this.returningToken ?? undefined,
              new_person: this.newPerson || undefined,
              locale: this.locale,
            };
      const epoch = this.epoch;
      const answer = await api<{ policies: KioskPolicy[]; config_stale?: boolean }>("/kiosk/policies", {
        method: "POST",
        body: JSON.stringify(body),
      });
      if (epoch !== this.epoch) return [];
      // Serveur plus récent que la configuration chargée : relue au prochain retour à l'accueil (configChanged).
      if (answer.config_stale) this.configStale = true;
      const policies = answer.policies;
      this.policies = policies;
      return policies;
    },
    sign(dataUrl: string | null) {
      this.signature = dataUrl;
      const { signature: _ignored, ...rest } = this.errors;
      void _ignored;
      this.errors = rest;
      this.touch();
    },
    // Visiteur pré-annoncé reconnu (QR ou e-mail, après sa confirmation) : on enchaîne sur le parcours de son type.
    async startAnnounced(
      token: string,
      info: {
        greeting?: Greeting | null;
        host: { name: string };
        visitor_type: string;
        facts?: KioskFacts | null;
        type?: KioskVisitorType;
      },
    ) {
      this.action = "announced";
      this.facts = info.facts ?? null;
      this.arrivalToken = token;
      this.announced = { host: info.host, visitor_type: info.visitor_type };
      this.greeting = info.greeting ?? null;
      this.typeId = info.visitor_type;
      this.unlistedType = info.type ?? null;
      this.step = 0;
      if (this.flow[0] === "summary" && !(await this.submit())) return;
      this.screen = this.flow[0] ?? "welcome";
      this.touch();
    },
    // Déjà venu·e sans rendez-vous (V2-2, Q2) : la fiche est reprise par le serveur (jeton scellé) ; le visiteur choisit son
    // motif (type) et son hôte, puis la suite du parcours, sans retaper son identité. Langue de sa fiche si l'entité la propose.
    // Fiche montrée (point 2) : ses valeurs, modifiées ou non, deviennent la saisie d'identité envoyée à l'arrivée.
    startReturning(
      token: string,
      greeting: Greeting | null,
      locale: string | null,
      facts: KioskFacts | null = null,
      card: ReturningCard | null = null,
      values: Record<string, string> = {},
    ) {
      this.action = "returning";
      this.facts = facts;
      this.returningToken = token;
      this.card = card;
      this.values = { ...this.values, ...values };
      this.greeting = greeting;
      if (locale && this.tenant?.locales.includes(locale)) this.locale = locale;
      this.screen = "type";
      if (this.visitorTypes.length === 1) this.chooseType(this.visitorTypes[0].public_id);
      this.touch();
    },
    // Confirmation d'une identification (« C'est bien moi », ou le nom touché dans « Qui êtes-vous ? ») : salutation,
    // jeton et faits, seulement maintenant (décision de 22h00). null si la réponse arrive après un retour à l'accueil.
    async confirmIdentity(ref: string): Promise<IdentityConfirmed | null> {
      const epoch = this.epoch;
      const result = await api<IdentityConfirmed>("/kiosk/identification/confirm", {
        method: "POST",
        body: JSON.stringify({ tenant: this.tenant?.public_id, ref, locale: this.locale }),
      });
      if (epoch !== this.epoch) return null;
      this.touch();
      return result;
    },
    registerScreens(names: string[]) {
      this.availableScreens = names;
    },
    setValue(key: string, value: FieldValue) {
      this.values = { ...this.values, [key]: value };
      this.errors = Object.fromEntries(Object.entries(this.errors).filter(([k]) => k !== key));
      this.touch();
    },
    chooseHost(host: { id: string; name: string }) {
      this.host = host;
      this.touch();
    },
    // Avance d'un écran ; l'arrivée est enregistrée au passage vers le récapitulatif, en une seule requête.
    async advance() {
      if (this.resumeFrom && this.screen === this.resumeFrom && !this.result) {
        if (!(await this.submit())) return;
        this.step = this.flow.indexOf("summary");
        this.screen = "summary";
        this.touch();
        return;
      }
      // Personne déjà présente (URG-01, REC-05) : refusée dès l'identité, avant l'hôte, le règlement et sa signature.
      if (this.screen === "identity" && this.action === "unannounced" && !(await this.presenceCheck()))
        return;
      const upcoming = this.flow[this.step + 1];
      if (upcoming === "summary" && !this.result) {
        if (!(await this.submit())) return;
      }
      this.next();
    },
    async submit(): Promise<boolean> {
      if (!this.tenant || !this.visitorType) return false;
      this.submitting = true;
      try {
        // Langue du visiteur : messages d'erreur et textes du site rendus dans cette langue.
        const signing = {
          signature: this.signature,
          policies: (this.policies ?? []).map((p) => ({ id: p.id, version: p.version })),
          tasks: this.confirmedTasks,
          safety_viewed: this.safetyViewed,
          // Jamais de photo sans consentement (KIO-11) ; le serveur l'ignore de toute façon.
          photo: this.photoConsent ? this.photo : null,
          photo_consent: this.photoConsent,
        };
        const body =
          this.action === "announced"
            ? { tenant: this.tenant.public_id, token: this.arrivalToken, locale: this.locale, ...signing }
            : {
                ...signing,
                tenant: this.tenant.public_id,
                visitor_type: this.visitorType.public_id,
                host: this.host?.id,
                answers: this.values,
                participants_count: this.visitorType.group_visit ? this.participants : undefined,
                returning: this.returningToken ?? undefined,
                new_person: this.newPerson || undefined,
                sms_consent: this.smsConsent || undefined,
                // Case des rappels : jamais pré-cochée sans rendez-vous (contact inconnu avant l'envoi) ; elle ne part que
                // cochée. Le retrait (« false ») n'est envoyé que pour une case PRÉ-COCHÉE puis décochée (contrat SmsConsent).
                sms_reminders: this.visitorType.sms_reminders_offered && this.smsReminders ? true : undefined,
                locale: this.locale,
              };
        const path = this.action === "announced" ? "/kiosk/arrivals" : "/kiosk/check_ins";
        const epoch = this.epoch;
        const result = await api<ArrivalResult>(path, { method: "POST", body: JSON.stringify(body) });
        if (epoch !== this.epoch) return false;
        this.result = result;
        if (this.context?.remote) this.remoteDone = true;
        return true;
      } catch (e) {
        // Passage déjà ouvert à ce nom (URG-01, REC-05) : message neutre de l'écran en cours, rien d'enregistré.
        if (e instanceof ApiError && (e.payload as { error?: string } | null)?.error === "already_present") {
          this.errors = { _base: "already_present" };
          return false;
        }
        const fields =
          e instanceof ApiError ? (e.payload as { fields?: Record<string, string> } | null)?.fields : null;
        this.errors = fields ?? { _base: "error" };
        // Revue N6/N7 : refus pour une AUTRE personne (prénom et nom changés) : la tablette oublie la fiche montrée, vide
        // les seuls champs préremplis que la personne n'a pas touchés (ce qu'elle a tapé reste) et lui demande de
        // compléter ; le renvoi GARDE le jeton (la fiche montrée reste contrôlée par la liste de surveillance et le refus
        // journalisé) et porte new_person : le serveur ne retire plus rien de la saisie.
        const otherPerson =
          e instanceof ApiError && (e.payload as { other_person?: boolean } | null)?.other_person === true;
        if (fields && this.card && otherPerson) {
          for (const field of this.card.fields) {
            if (field.value != null && `${this.values[field.key] ?? ""}`.trim() === field.value)
              this.values = { ...this.values, [field.key]: "" };
          }
          this.card = null;
          this.completeInfo = true;
        }
        // Refus pour un écran que cette tablette ne connaît pas (parcours changé depuis son chargement, audit neutre du
        // 26/11) : relire l'état puis rouvrir l'écran demandé ; sinon, un message visible, jamais un écran muet.
        if (!this.goToFirstError() && fields) {
          this.configStale = true;
          // Recontrôle 20h31 (MAJEUR) : le visiteur recommence DANS SA LANGUE ; l'écran (vue-i18n) n'a pas changé, la
          // langue envoyée avec l'arrivée et les e-mails non plus.
          const locale = this.locale;
          this.reset();
          this.locale = locale;
          this.updatedNotice = true;
          // À l'accueil, la nouvelle version s'applique AUSSITÔT (sans les 20 s de repos) tant que personne n'a recommencé :
          // sinon le visiteur qui recommence tout de suite retomberait sur l'ancien parcours, donc sur le même refus.
          this.updating = true;
          void this.refreshContext({ atRestOnly: true, immediate: true }).finally(
            () => (this.updating = false),
          );
        }
        return false;
      } finally {
        this.submitting = false;
      }
    },
    // Relit l'état de la tablette (types, parcours, textes) sans effacer la saisie en cours. Point 18 (M16) : les
    // fichiers de la nouvelle version (logo, fond) sont chargés AVANT la bascule ; un échec garde l'ancienne version
    // affichée, le dit au serveur (battement) et réessaie après RELEASE_RETRY_SECONDS. Vrai si la version est appliquée.
    // atRestOnly (application d'une version publiée) : le repos est REVÉRIFIÉ juste avant la bascule, après les attentes
    // réseau et fichiers (contrôle de code B1) : un visiteur qui touche pendant le chargement garde l'ancienne version,
    // appliquée au repos suivant (configStale reste vrai).
    async refreshContext(options: { atRestOnly?: boolean; immediate?: boolean } = {}): Promise<boolean> {
      this.lastRefreshAttemptAt = Date.now();
      this.refreshing = true;
      try {
        return await this.loadContext(options.atRestOnly ?? false, options.immediate ?? false);
      } finally {
        this.refreshing = false;
      }
    },
    async loadContext(atRestOnly: boolean, immediate: boolean): Promise<boolean> {
      let fresh: KioskContext;
      try {
        fresh = await Promise.race([
          api<KioskContext>("/kiosk/state"),
          new Promise<never>((_, reject) => setTimeout(() => reject(new Error("timeout")), STATE_TIMEOUT_MS)),
        ]);
      } catch {
        // Réseau coupé : la tablette garde son état ; le battement suivant réessaiera.
        return false;
      }
      if (!(await preloadAssets(fresh))) {
        this.failedVersion = fresh.config_version ?? null;
        return false;
      }
      // immediate : retour forcé à l'accueil après un refus (saisie effacée, langue du visiteur gardée) ; sinon le repos
      // complet (20 s sans toucher).
      // Revue f4 : un panneau ouvert sur l'accueil (confidentialité, QR) bloque aussi l'application immédiate.
      if (
        atRestOnly &&
        !(immediate ? this.screen === "welcome" && !this.submitting && this.openPanels === 0 : this.atRest())
      )
        return false;
      this.context = {
        ...fresh,
        preview: this.context?.preview ?? fresh.preview,
        remote: this.context?.remote ?? null,
      };
      this.configStale = false;
      this.failedVersion = null;
      // Langue retirée par la nouvelle version : celle de l'entité par défaut (même règle que le choix de l'entité).
      if (this.tenant && !this.tenant.locales.includes(this.locale)) this.locale = this.tenant.default_locale;
      this.syncRelease();
      return true;
    },
    // Battement (App.vue) : la configuration a changé ; appliquée au repos seulement (point 18), jamais pendant un visiteur.
    configChanged(version: string | undefined) {
      if (!version || version === this.context?.config_version) return;
      this.configStale = true;
      this.applyIfAtRest();
    },
    // Tablette au repos (point 18) : accueil, aucun visiteur en cours, aucun toucher depuis RELEASE_REST_SECONDS.
    atRest(now = Date.now()): boolean {
      return (
        !this.inJourney &&
        !this.submitting &&
        this.openPanels === 0 &&
        now - this.lastActivityAt >= RELEASE_REST_SECONDS * 1000
      );
    },
    panelOpened() {
      this.openPanels += 1;
    },
    panelClosed() {
      this.openPanels = Math.max(0, this.openPanels - 1);
    },
    // Appelé chaque seconde (App.vue) et à chaque battement : applique une version en attente si la tablette est au
    // repos ; après un échec, pas plus d'un essai par RELEASE_RETRY_SECONDS.
    applyIfAtRest(now = Date.now()) {
      if (!this.configStale || !this.atRest(now)) return;
      if (this.refreshing) return; // un seul chargement à la fois (M1)
      if (this.failedVersion && now - this.lastRefreshAttemptAt < RELEASE_RETRY_SECONDS * 1000) return;
      void this.refreshContext({ atRestOnly: true });
    },
    // En-tête X-Seuil-Release : version que ce visiteur voit (entité choisie), pour que le serveur valide son parcours
    // sur cette version même si une publication tombe pendant qu'il le fait.
    syncRelease() {
      // Aucune entité choisie : rien à valider ; entité sans version publiée : « none » (contrôle de code m2), pour qu'un
      // parcours commencé avant la toute première publication reste lu en direct.
      if (!this.tenant) delete defaultHeaders[RELEASE_HEADER];
      else defaultHeaders[RELEASE_HEADER] = this.tenant.release?.id ?? "none";
    },
    // Ramène le visiteur sur l'écran du premier champ refusé par le serveur ; faux si aucun écran ne correspond.
    goToFirstError(): boolean {
      const keys = Object.keys(this.errors);
      const fields = this.visitorType?.fields ?? [];
      const target =
        keys.includes("signature") || keys.includes("policy")
          ? "policy"
          : keys.includes("tasks")
            ? "tasks"
            : keys.includes("safety")
              ? "safety"
              : keys.includes("photo")
                ? "photo"
                : keys.includes("host")
                  ? "host"
                  : keys.includes("participants_count") ||
                      fields.some((f) => keys.includes(f.key) && f.standard)
                    ? "identity"
                    : fields.some((f) => keys.includes(f.key))
                      ? "form"
                      : null;
      if (target && DEFERRED_SCREENS.includes(target) && !this.unlocked.includes(target))
        this.unlocked = [...this.unlocked, target];
      if (target === "identity" && this.action === "returning" && !this.unlocked.includes("identity"))
        this.unlocked = [...this.unlocked, "identity"];
      if (target === "policy") this.policyDue = true;
      const index = target ? this.flow.indexOf(target) : -1;
      if (index >= 0) {
        this.step = index;
        this.screen = target!;
        this.resumeFrom = target;
        return true;
      }
      return false;
    },
    touch() {
      this.lastActivityAt = Date.now();
    },
    // Retour à l'accueil : toute donnée saisie disparaît (KIO-08). L'entité implicite est conservée.
    reset() {
      this.home();
      this.tenantId =
        this.context && this.context.tenants.length === 1 ? this.context.tenants[0].public_id : null;
      this.locale = this.context?.locale ?? "fr";
      this.syncRelease();
    },
    inactive(now = Date.now()) {
      return now - this.lastActivityAt >= INACTIVITY_SECONDS * 1000;
    },
  },
});

// Point 18 (M16) : charge les fichiers du thème de la nouvelle version avant de l'afficher ; faux si l'un échoue ou
// dépasse ASSET_TIMEOUT_MS. Hors navigateur (tests unitaires sans Image), rien à charger.
async function preloadAssets(context: KioskContext): Promise<boolean> {
  if (typeof Image === "undefined") return true;
  const urls = context.tenants
    .flatMap((tenant) => Object.values(tenant.theme?.assets ?? {}))
    .filter(Boolean) as string[];
  const results = await Promise.all(
    urls.map(
      (url) =>
        new Promise<boolean>((resolve) => {
          const image = new Image();
          const timer = setTimeout(() => resolve(false), ASSET_TIMEOUT_MS);
          image.onload = () => {
            clearTimeout(timer);
            resolve(true);
          };
          image.onerror = () => {
            clearTimeout(timer);
            resolve(false);
          };
          image.src = url;
        }),
    ),
  );
  return results.every(Boolean);
}

// Corps du battement (/kiosk/heartbeat) : ce que la tablette affiche, si elle est utilisée, l'échec éventuel du chargement
// d'une nouvelle version (M16) et la version publiée de chaque entité affichée ; aucune donnée du visiteur.
export function heartbeatPayload(store: ReturnType<typeof useKioskStore>) {
  return {
    applied: store.context?.config_version ?? null,
    busy: store.inUse,
    failed: store.failedVersion,
    releases: (store.context?.tenants ?? []).flatMap((t) => (t.release ? [t.release.sha] : [])),
  };
}
