import { createRouter, createWebHashHistory, type RouteRecordRaw } from "vue-router";
import Home from "@/app/views/Home.vue";
// Navigation du back-office par fragment (#/admin/sites) : Rails ne sert qu'une coquille /app, les
// données passent par les points JSON /app/… protégés par Pundit (ADR-0009).
export const routes: RouteRecordRaw[] = [
  { path: "/", name: "home", component: Home },
  { path: "/visits", name: "visits", component: () => import("@/app/views/Visits.vue") },
  { path: "/visits/new", name: "visit_new", component: () => import("@/app/views/VisitNew.vue") },
  { path: "/visits/:id", name: "visit", component: () => import("@/app/views/VisitDetail.vue") },
  { path: "/emergency", name: "emergency", component: () => import("@/app/views/Emergency.vue") },
  {
    path: "/evacuations/:id/roll-call",
    name: "roll_call",
    component: () => import("@/app/views/RollCall.vue"),
    props: true,
  },
  { path: "/presence", name: "presence", component: () => import("@/app/views/Presence.vue") },
  { path: "/registry", name: "registry", component: () => import("@/app/views/Registry.vue") },
  { path: "/visitors", name: "visitors", component: () => import("@/app/views/Visitors.vue") },
  { path: "/parcels", name: "parcels", component: () => import("@/app/views/Parcels.vue") },
  { path: "/approvals", name: "approvals", component: () => import("@/app/views/Approvals.vue") },
  { path: "/preferences", name: "preferences", component: () => import("@/app/views/Preferences.vue") },
  { path: "/admin/tenant", name: "tenant", component: () => import("@/app/views/admin/TenantSettings.vue") },
  {
    path: "/admin/notifications",
    name: "notifications",
    component: () => import("@/app/views/admin/Notifications.vue"),
  },
  { path: "/admin/webhooks", name: "webhooks", component: () => import("@/app/views/admin/Webhooks.vue") },
  {
    path: "/admin/integrations",
    name: "integrations",
    component: () => import("@/app/views/admin/Integrations.vue"),
  },
  { path: "/admin/directory", name: "directory", component: () => import("@/app/views/admin/Directory.vue") },
  { path: "/admin/roles", name: "roles", component: () => import("@/app/views/admin/Roles.vue") },
  {
    path: "/admin/api_tokens",
    name: "api_tokens",
    component: () => import("@/app/views/admin/ApiTokens.vue"),
  },
  // Demandes des personnes (RGPD-04) : la vue existait depuis f97e1b0 sans route (page vide) ; router.spec.ts le garde.
  {
    path: "/admin/data_subjects",
    name: "data_subjects",
    component: () => import("@/app/views/admin/DataSubjects.vue"),
  },
  {
    path: "/admin/retention",
    name: "retention",
    component: () => import("@/app/views/admin/RetentionRules.vue"),
  },
  {
    path: "/admin/email_templates",
    name: "email_templates",
    component: () => import("@/app/views/admin/EmailTemplates.vue"),
  },
  { path: "/audit", name: "audit", component: () => import("@/app/views/AuditLog.vue") },
  { path: "/statistics", name: "statistics", component: () => import("@/app/views/Statistics.vue") },
  { path: "/watchlist", name: "watchlist", component: () => import("@/app/views/Watchlist.vue") },
  { path: "/admin/sites", name: "sites", component: () => import("@/app/views/admin/Sites.vue") },
  // V2-1 : employés déclarés par site (liste d'urgence indépendante du pointage).
  {
    path: "/admin/site_staff",
    name: "site_staff",
    component: () => import("@/app/views/admin/SiteStaff.vue"),
  },
  // Studio de la tablette (V2-17/18) : onglets des lots, tablette simulée, publication.
  { path: "/admin/studio", name: "studio", component: () => import("@/app/views/admin/Studio.vue") },
  {
    path: "/admin/sites/:id",
    name: "site",
    component: () => import("@/app/views/admin/SiteEdit.vue"),
    props: true,
  },
  { path: "/admin/policies", name: "policies", component: () => import("@/app/views/admin/Policies.vue") },
  {
    path: "/admin/policies/:id",
    name: "policy",
    component: () => import("@/app/views/admin/PolicyEdit.vue"),
    props: true,
  },
  {
    path: "/admin/visitor_types",
    name: "visitor_types",
    component: () => import("@/app/views/admin/VisitorTypes.vue"),
  },
  {
    path: "/admin/visitor_types/:id",
    name: "visitor_type",
    component: () => import("@/app/views/admin/VisitorTypeEdit.vue"),
    props: true,
  },
  // Toute autre adresse : écran « introuvable » avec retour à l'accueil, jamais une zone vide (point 21, 27/11).
  { path: "/:pathMatch(.*)*", name: "not_found", component: () => import("@/app/views/NotFound.vue") },
];
export function createAppRouter() {
  return createRouter({ history: createWebHashHistory(), routes });
}
