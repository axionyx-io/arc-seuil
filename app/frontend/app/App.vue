<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { useRoute, useRouter } from "vue-router";
import { useSessionStore } from "@/app/stores/session";
import Icon from "@/components/Icon.vue";
import FocusPanel from "@/app/components/FocusPanel.vue";
import { setFirstStepsVisible } from "@/lib/firstSteps";
import { applyTheme, currentTheme, ensureStoredTheme, watchSystemTheme, type Theme } from "@/lib/theme";
import { watchTenant } from "@/lib/tenant_context";
import { followSkipLink } from "@/lib/skip_link";
import { trackInvalidFields, trackStickyTop } from "@/lib/scroll_below_sticky";
// Coque du back-office (ADR-0027, structure de bobine) : barre du haut (entité, bascule de thème, compte), menu latéral
// groupé sur ordinateur et tablette, onglets en bas et feuille « Plus » sur téléphone. Chaque entrée n'apparaît
// qu'avec la permission correspondante (le serveur revérifie tout).
const { t, te, locale } = useI18n();
const session = useSessionStore();
const route = useRoute();
const router = useRouter();
// Aide contextuelle « ? » (ADR-0027, étape 3) : un texte court par écran, nommé par la route ; panneau non modal en
// tête du contenu (FocusPanel : le focus y entre, Échap le ferme et le rend au bouton).
const help = ref(false);
const helpKey = computed(() => `app.help.screens.${String(route.name ?? "")}`);
const helpText = computed(() => (route.name && te(helpKey.value) ? t(helpKey.value) : null));

interface NavItem {
  to: string;
  label: string;
  icon: string;
  group: "desk" | "supervision" | "admin";
  show: boolean;
}
const can = (...permissions: string[]) => permissions.some((p) => session.can(p));
const allItems = computed<NavItem[]>(
  () =>
    [
      { to: "/", label: t("app.home"), icon: "home", group: "desk", show: true },
      {
        to: "/registry",
        label: t("app.registry.title"),
        icon: "clipboard",
        group: "desk",
        show: can("visits.read_all", "registry.read_site"),
      },
      {
        to: "/presence",
        label: t("app.presence.title"),
        icon: "users",
        group: "desk",
        show: can("presence.read_all", "presence.read_own"),
      },
      {
        to: "/visits",
        label: t("app.visits.title"),
        icon: "calendar",
        group: "desk",
        show: can("visits.read_all", "visits.read_own"),
      },
      {
        to: "/parcels",
        label: t("app.parcels.title"),
        icon: "list",
        group: "desk",
        show: can("badges.manage"),
      },
      {
        to: "/approvals",
        label: t("app.approvals.title"),
        icon: "check",
        group: "desk",
        // VIS-16 : droit d'approuver, ou responsable d'un collaborateur de l'entité (le serveur revérifie).
        show: can("visits.approve") || session.context?.approver === true,
      },
      {
        to: "/visitors",
        label: t("app.visitors.title"),
        icon: "book",
        group: "desk",
        show: can("visitors.read_all", "visits.create_any", "visits.create_own"),
      },
      {
        to: "/emergency",
        label: t("app.emergency.title"),
        icon: "alert",
        group: "desk",
        show: can("evacuation.manage"),
      },
      {
        to: "/watchlist",
        label: t("app.watchlist.title"),
        icon: "shield",
        group: "supervision",
        show: can("watchlist.manage"),
      },
      {
        to: "/statistics",
        label: t("app.stats.title"),
        icon: "chart",
        group: "supervision",
        show: can("stats.read"),
      },
      {
        to: "/audit",
        label: t("app.audit.title"),
        icon: "list",
        group: "supervision",
        show: can("audit.read_all", "audit.read_own"),
      },
      {
        to: "/admin/tenant",
        label: t("app.admin.tenant"),
        icon: "building",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/sites",
        label: t("app.admin.sites"),
        icon: "door",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/site_staff",
        label: t("app.site_staff.title"),
        icon: "users",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/studio",
        label: t("app.admin.studio"),
        icon: "door",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/visitor_types",
        label: t("app.admin.visitor_types"),
        icon: "user",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/policies",
        label: t("app.admin.policies"),
        icon: "check",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/integrations",
        label: t("app.integrations.title"),
        icon: "plug",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/webhooks",
        label: t("app.webhooks.title"),
        icon: "plug",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/api_tokens",
        label: t("app.api_tokens.title"),
        icon: "key",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/notifications",
        label: t("app.notifications.title"),
        icon: "mail",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/email_templates",
        label: t("app.email_templates.title"),
        icon: "mail",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/retention",
        label: t("app.retention.title"),
        icon: "trash",
        group: "admin",
        show: can("settings.manage"),
      },
      {
        to: "/admin/data_subjects",
        label: t("app.data_subjects.title"),
        icon: "eye",
        group: "admin",
        show: can("privacy.manage"),
      },
      {
        to: "/admin/roles",
        label: t("app.roles.title"),
        icon: "key",
        group: "admin",
        show: can("roles.manage"),
      },
      {
        to: "/admin/directory",
        label: t("app.directory.title"),
        icon: "users",
        group: "admin",
        show: can("roles.manage"),
      },
    ] as NavItem[],
);
const items = computed(() => allItems.value.filter((item) => item.show));
// Adresse tapée à la main (#/admin/api_tokens…) d'un écran que le rôle ne voit pas dans le menu : message clair au lieu
// d'un écran vide ou d'un formulaire inutilisable (revue du 12/11, T16). Le serveur refuse de toute façon (Pundit).
const forbidden = computed(() => {
  const path = route.matched[0]?.path ?? route.path;
  if (path === "/") return false;
  const owner = allItems.value
    .filter((item) => item.to !== "/" && (path === item.to || path.startsWith(`${item.to}/`)))
    .sort((a, b) => b.to.length - a.to.length)[0];
  return owner ? !owner.show : false;
});
const groups = computed(() =>
  (["desk", "supervision", "admin"] as const)
    .map((key) => ({ key, items: items.value.filter((i) => i.group === key) }))
    .filter((g) => g.items.length),
);
// Téléphone : les quatre premières entrées de l'accueil des visiteurs en onglets, le reste dans « Plus ».
const tabs = computed(() => items.value.filter((i) => i.group === "desk").slice(0, 4));
const sheet = computed(() => items.value.filter((i) => !tabs.value.includes(i)));
const more = ref(false);
const account = ref(false);
// Libellé de la bascule = thème AFFICHÉ : choix retenu posé s'il manque, puis suivi du système
// et des choix faits dans un autre onglet.
ensureStoredTheme();
const theme = ref<Theme>(currentTheme());
const stopThemeWatch = watchSystemTheme((value) => (theme.value = value));
// Nom de l'entité renommée ailleurs (autre compte, autre onglet) :.
const stopTenantWatch = watchTenant(
  () => session.context?.tenant ?? null,
  (tenant) => {
    if (session.context) session.context.tenant = { ...session.context.tenant, name: tenant.name };
  },
);
const initials = computed(
  () =>
    (session.user?.name ?? "?")
      .split(/\s+/)
      .map((part) => part[0])
      .join("")
      .slice(0, 2)
      .toUpperCase() || "?",
);
function chooseLanguage(code: string) {
  window.location.assign(`/app?locale=${encodeURIComponent(code)}${window.location.hash}`);
}
function toggleTheme() {
  theme.value = theme.value === "dark" ? "light" : "dark";
  applyTheme(theme.value);
}
function reopenFirstSteps() {
  account.value = false;
  setFirstStepsVisible(true);
  void router.push("/");
}
// Déconnexion : le formulaire du serveur (#sign-out), qui purge d'abord la copie hors ligne (lot 2).
function signOut() {
  document.querySelector<HTMLFormElement>("#sign-out")?.requestSubmit();
}
function closeMenus(event: Event) {
  if (event instanceof KeyboardEvent && event.key !== "Escape") return;
  if (event instanceof MouseEvent && (event.target as Element | null)?.closest?.(".avatar-menu")) return;
  account.value = false;
  if (event instanceof KeyboardEvent) more.value = false;
}
watch(
  () => route.fullPath,
  () => {
    more.value = false;
    account.value = false;
    help.value = false;
  },
);
// --sticky-top MESURÉ (bandeau de démonstration + barre du haut) : scroll-padding de la page et rubans collants (démo
// e33b6b0e, relecture2 15h10).
let stickyTop: ReturnType<typeof trackStickyTop> | null = null;
watch(
  () => route.fullPath,
  () => nextTick(() => stickyTop?.refresh()),
);
let stopInvalid: (() => void) | null = null;
onMounted(() => {
  stickyTop = trackStickyTop();
  stopInvalid = trackInvalidFields();
  document.addEventListener("mousedown", closeMenus);
  document.addEventListener("keydown", closeMenus);
});
onBeforeUnmount(() => {
  document.removeEventListener("mousedown", closeMenus);
  document.removeEventListener("keydown", closeMenus);
  stopThemeWatch();
  stopTenantWatch();
  stickyTop?.stop();
  stopInvalid?.();
});
</script>
<template>
  <div class="shell">
    <a class="skip" href="#main" @click="followSkipLink">{{ t("app.shell.skip") }}</a>
    <header class="topbar">
      <div class="brand">
        <!-- Nom de l'entité prioritaire sur téléphone (§7.5, ADM-01, 28/11 20h18) : deux lignes sous 480 px, nom complet en
             info-bulle ; le texte entier reste le nom accessible. -->
        <span class="brand-name" :title="session.tenant?.name">{{ session.tenant?.name }}</span>
        <span class="brand-site">{{ t("app.shell.product") }}</span>
      </div>
      <div class="grow" />
      <!-- VIS-16 : visites à approuver, visibles même sans adresse e-mail. -->
      <!-- Sous 480 px : icône et badge chiffré ; nom accessible « N à approuver » gardé (aria-label). -->
      <RouterLink
        v-if="session.approvalsPending > 0"
        to="/approvals"
        class="topbar-count"
        data-testid="approvals-pending"
        :aria-label="t('app.approvals.pending_count', session.approvalsPending)"
        :title="t('app.approvals.pending_count', session.approvalsPending)"
      >
        <Icon name="check" class="topbar-count-icon" />
        <span class="topbar-count-badge" aria-hidden="true">{{ session.approvalsPending }}</span>
        <span class="topbar-count-label" aria-hidden="true">{{
          t("app.approvals.pending_count", session.approvalsPending)
        }}</span>
      </RouterLink>
      <button
        v-if="helpText"
        type="button"
        class="icon-btn"
        data-testid="help-toggle"
        :aria-label="t('app.help.button')"
        :aria-expanded="help"
        @click="help = !help"
      >
        <Icon name="help" />
      </button>
      <!-- Langue du back-office (audit neutre du 26/11 : aucun choix, le navigateur décidait) : gardée par la session. -->
      <select
        class="language-select"
        data-testid="language-select"
        :aria-label="t('app.shell.language')"
        :value="locale"
        @change="chooseLanguage(($event.target as HTMLSelectElement).value)"
      >
        <option value="fr" lang="fr">FR</option>
        <option value="de" lang="de">DE</option>
        <option value="en" lang="en">EN</option>
      </select>
      <button
        type="button"
        class="icon-btn"
        data-testid="theme-toggle"
        :aria-label="theme === 'dark' ? t('app.shell.to_light') : t('app.shell.to_dark')"
        @click="toggleTheme"
      >
        <Icon :name="theme === 'dark' ? 'sun' : 'moon'" />
      </button>
      <span class="user-name" data-testid="signed-in">{{ session.user?.name }}</span>
      <div class="avatar-menu">
        <!-- Le nom accessible commence par les initiales affichées (WCAG 2.5.3, texte visible dans le nom). -->
        <button
          type="button"
          class="avatar-btn"
          data-testid="account-menu"
          :aria-label="`${initials} — ${t('app.shell.account', { name: session.user?.name })}`"
          aria-haspopup="menu"
          :aria-expanded="account"
          @click="account = !account"
        >
          <span aria-hidden="true">{{ initials }}</span>
        </button>
        <div v-if="account" class="menu-pop" role="menu" :aria-label="t('app.shell.account_menu')">
          <p class="menu-head">{{ t("app.signed_in_as", { name: session.user?.name }) }}</p>
          <button
            type="button"
            class="menu-item"
            role="menuitem"
            data-action="first-steps"
            @click="reopenFirstSteps"
          >
            <Icon name="help" :size="18" />{{ t("app.first_steps.reopen") }}
          </button>
          <a
            v-if="session.context?.several_tenants"
            href="/app/tenant_selections"
            class="menu-item"
            role="menuitem"
            data-action="switch-tenant"
          >
            <Icon name="building" :size="18" />{{ t("app.shell.switch_tenant") }}
          </a>
          <RouterLink
            to="/preferences"
            class="menu-item"
            role="menuitem"
            data-action="preferences"
            @click="account = false"
          >
            <Icon name="mail" :size="18" />{{ t("app.preferences.title") }}
          </RouterLink>
          <button type="button" class="menu-item" role="menuitem" @click="signOut">
            <Icon name="logout" :size="18" />{{ t("app.shell.sign_out") }}
          </button>
        </div>
      </div>
    </header>
    <div class="body">
      <nav class="sidebar" :aria-label="t('app.navigation')">
        <template v-for="group in groups" :key="group.key">
          <p v-if="group.key !== 'desk'" class="nav-group">{{ t(`app.shell.groups.${group.key}`) }}</p>
          <RouterLink v-for="item in group.items" :key="item.to" :to="item.to" class="navlink">
            <Icon :name="item.icon" /><span>{{ item.label }}</span>
          </RouterLink>
        </template>
        <div class="grow" />
        <p class="powered">{{ t("app.shell.product") }}</p>
      </nav>
      <main id="main" class="main" tabindex="-1">
        <FocusPanel
          v-if="help && helpText"
          :title="t('app.help.title')"
          testid="help-panel"
          class="help-panel"
          @cancel="help = false"
        >
          <p>{{ helpText }}</p>
          <button type="button" class="button button--small button--ghost" @click="help = false">
            {{ t("app.help.close") }}
          </button>
        </FocusPanel>
        <!-- Écran absent du menu du rôle : une information neutre, jamais une bande d'alerte rouge (refonte visuelle du 27/11). -->
        <p v-if="forbidden" role="status" class="notice-info" data-testid="forbidden">
          {{ t("app.forbidden_screen") }}
        </p>
        <!-- Une fiche ouverte par l'adresse est remontée quand son identifiant change (audit neutre du 26/11, « page
             figée » : l'enregistrement partait vers la fiche précédente). -->
        <RouterView v-else :key="route.path" />
      </main>
    </div>
    <nav class="tabbar" :aria-label="t('app.navigation')">
      <RouterLink v-for="item in tabs" :key="item.to" :to="item.to" class="tab">
        <Icon :name="item.icon" /><span>{{ item.label }}</span>
      </RouterLink>
      <button
        v-if="sheet.length"
        type="button"
        class="tab"
        :aria-expanded="more"
        aria-controls="more-sheet"
        @click="more = !more"
      >
        <Icon name="more" /><span>{{ t("app.shell.more") }}</span>
      </button>
    </nav>
    <template v-if="more">
      <div class="sheet-backdrop" @click="more = false" />
      <div id="more-sheet" class="sheet" role="dialog" aria-modal="true" :aria-label="t('app.shell.more')">
        <div class="sheet-head">
          <h2>{{ t("app.shell.more") }}</h2>
          <button type="button" class="icon-btn" :aria-label="t('common.close')" @click="more = false">
            <Icon name="x" />
          </button>
        </div>
        <nav :aria-label="t('app.shell.more')">
          <RouterLink v-for="item in sheet" :key="item.to" :to="item.to" class="navlink">
            <Icon :name="item.icon" /><span>{{ item.label }}</span>
          </RouterLink>
        </nav>
      </div>
    </template>
  </div>
</template>
