<script setup lang="ts">
import { onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { formatInAppZone } from "@/lib/datetime";
import { api } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import LoadFailed from "@/components/LoadFailed.vue";
// Webhooks sortants (INT-08) : URL HTTPS et événements par point de terminaison ; le secret de signature n'est montré
// qu'une fois, à la création ou à son renouvellement. Livraisons récentes avec leur état.
interface Webhook {
  id: string;
  url: string;
  events: string[];
  active: boolean;
  created_at: string;
}
interface Delivery {
  id: string;
  webhook: string;
  event: string;
  status: string;
  attempts: number;
  error: string | null;
  at: string;
}
const { t, locale } = useI18n();
const webhooks = ref<Webhook[]>([]);
const deliveries = ref<Delivery[]>([]);
const events = ref<string[]>([]);
const draft = reactive({ url: "", events: [] as string[] });
const secret = ref<string | null>(null);
// Retour à côté du bouton (« Suspendre » ne disait rien ; le secret d'un nouveau point
// s'affichait en haut de la page, loin du formulaire) ; un point retiré quitte la liste, son retour s'affiche en tête.
const fb = useActionFeedback();
const secretAt = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
async function load() {
  let result: { webhooks: Webhook[]; deliveries: Delivery[]; events: string[] };
  try {
    result = await api<typeof result>("/app/admin/webhooks");
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
    return;
  }
  webhooks.value = result.webhooks;
  deliveries.value = result.deliveries;
  events.value = result.events;
  if (!draft.events.length) draft.events = [...result.events];
}
async function run(key: string, success: string, action: () => Promise<void>, failKey = key) {
  fb.clear();
  secret.value = null;
  try {
    await action();
    if (success) fb.ok(key, success);
    await load();
  } catch (e) {
    fb.fail(failKey, e);
  }
}
function create() {
  return run("create", t("app.feedback.webhook_created"), async () => {
    const result = await api<{ webhook: Webhook & { secret: string } }>("/app/admin/webhooks", {
      method: "POST",
      body: JSON.stringify({ webhook: draft }),
    });
    secret.value = result.webhook.secret;
    secretAt.value = "create";
    draft.url = "";
  });
}
function toggle(hook: Webhook) {
  return run(
    `row:${hook.id}`,
    t(hook.active ? "app.feedback.webhook_paused" : "app.feedback.webhook_resumed"),
    async () => {
      await api(`/app/admin/webhooks/${hook.id}`, {
        method: "PATCH",
        body: JSON.stringify({ webhook: { active: !hook.active } }),
      });
    },
  );
}
function rotate(hook: Webhook) {
  return run(`row:${hook.id}`, t("app.feedback.webhook_rotated"), async () => {
    const result = await api<{ webhook: Webhook & { secret: string } }>(`/app/admin/webhooks/${hook.id}`, {
      method: "PATCH",
      body: JSON.stringify({ webhook: { active: hook.active }, rotate_secret: true }),
    });
    secret.value = result.webhook.secret;
    secretAt.value = `row:${hook.id}`;
  });
}
// Essai de signature : le serveur construit l'envoi signé d'un « ping » et le vérifie comme un
// récepteur (guide de l'API) ; l'écran montre la cible, les en-têtes et le verdict, jamais le secret.
interface SignatureCheck {
  verified: boolean;
  target: string;
  headers: Record<string, string>;
  body: string;
}
const check = ref<{ hook: Webhook; result: SignatureCheck } | null>(null);
// Échec de l'essai à côté du bouton de la ligne ; le verdict s'affiche dans le panneau qui s'ouvre.
function checkSignature(hook: Webhook) {
  return run(`row:${hook.id}`, "", async () => {
    const result = await api<SignatureCheck>(`/app/admin/webhooks/${hook.id}/check_signature`, {
      method: "POST",
    });
    check.value = { hook, result };
  });
}
function remove(hook: Webhook) {
  // Retirer efface aussi l'historique des livraisons (audit neutre du 26/11 : aucune confirmation).
  if (!window.confirm(t("app.webhooks.confirm_remove", { url: hook.url }))) return;
  return run(
    "list",
    t("app.webhooks.removed"),
    async () => {
      await api(`/app/admin/webhooks/${hook.id}`, { method: "DELETE" });
    },
    `row:${hook.id}`,
  );
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="webhooks">
    <h1>{{ t("app.webhooks.title") }}</h1>
    <p class="muted" data-testid="webhooks-intro">{{ t("app.webhooks.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <ActionFeedback :feedback="fb" at="list" />
    <table v-if="webhooks.length" class="table">
      <thead>
        <tr>
          <th>{{ t("app.webhooks.url") }}</th>
          <th>{{ t("app.webhooks.events") }}</th>
          <th>{{ t("app.webhooks.state") }}</th>
          <th>
            <span class="visually-hidden">{{ t("app.desk.actions") }}</span>
          </th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="hook in webhooks" :key="hook.id">
          <td>{{ hook.url }}</td>
          <td>{{ hook.events.join(", ") }}</td>
          <td>{{ hook.active ? t("app.webhooks.active") : t("app.webhooks.paused") }}</td>
          <td>
            <button type="button" class="link" @click="toggle(hook)">
              {{ hook.active ? t("app.webhooks.pause") : t("app.webhooks.resume") }}
            </button>
            <button type="button" class="link" @click="rotate(hook)">{{ t("app.webhooks.rotate") }}</button>
            <button type="button" class="link" @click="checkSignature(hook)">
              {{ t("app.webhooks.check.button") }}
            </button>
            <button type="button" class="link" @click="remove(hook)">{{ t("app.remove") }}</button>
            <ActionFeedback :feedback="fb" :at="`row:${hook.id}`" />
            <div
              v-if="secret && secretAt === `row:${hook.id}`"
              role="status"
              class="flash flash--notice"
              data-testid="webhook-secret"
            >
              {{ t("app.webhooks.secret_once") }} <code>{{ secret }}</code>
            </div>
          </td>
        </tr>
      </tbody>
    </table>
    <section
      v-if="check"
      class="panel"
      data-testid="webhook-signature-check"
      role="status"
      :aria-label="t('app.webhooks.check.title')"
    >
      <h2>{{ t("app.webhooks.check.title") }}</h2>
      <p :class="['flash', check.result.verified ? 'flash--notice' : 'flash--alert']">
        {{ check.result.verified ? t("app.webhooks.check.verified") : t("app.webhooks.check.failed") }}
      </p>
      <p class="muted small">{{ t("app.webhooks.check.intro") }}</p>
      <dl class="small">
        <dt>{{ t("app.webhooks.check.target") }}</dt>
        <dd>
          <code>POST {{ check.result.target }}</code>
        </dd>
        <dt>{{ t("app.webhooks.check.headers") }}</dt>
        <dd v-for="(value, name) in check.result.headers" :key="name">
          <code>{{ name }} : {{ value }}</code>
        </dd>
        <dt>{{ t("app.webhooks.check.body") }}</dt>
        <dd>
          <code class="break">{{ check.result.body }}</code>
        </dd>
      </dl>
    </section>
    <form class="form" data-testid="webhook-new" @submit.prevent="create">
      <fieldset>
        <legend>{{ t("app.webhooks.new") }}</legend>
        <div class="field">
          <label for="webhook-url">{{ t("app.webhooks.url") }}</label>
          <input
            id="webhook-url"
            v-model="draft.url"
            type="url"
            required
            maxlength="500"
            placeholder="https://"
          />
        </div>
        <label v-for="event in events" :key="event" class="check">
          <input v-model="draft.events" type="checkbox" :value="event" />
          {{ t(`app.webhooks.event_names.${event.replace(".", "_")}`) }}
        </label>
        <button type="submit" class="button">{{ t("app.webhooks.add") }}</button>
        <ActionFeedback :feedback="fb" at="create" />
        <div
          v-if="secret && secretAt === 'create'"
          role="status"
          class="flash flash--notice"
          data-testid="webhook-secret"
        >
          {{ t("app.webhooks.secret_once") }} <code>{{ secret }}</code>
        </div>
      </fieldset>
    </form>
    <h3>{{ t("app.webhooks.deliveries") }}</h3>
    <p v-if="!deliveries.length && !loadError" class="muted">{{ t("app.webhooks.no_delivery") }}</p>
    <table v-else-if="deliveries.length" class="table" data-testid="webhook-deliveries">
      <tbody>
        <tr v-for="delivery in deliveries" :key="delivery.id">
          <td>
            {{
              formatInAppZone(delivery.at, locale, {
                year: "numeric",
                month: "short",
                day: "numeric",
                hour: "2-digit",
                minute: "2-digit",
              })
            }}
          </td>
          <td>{{ delivery.event }}</td>
          <td>{{ t(`app.webhooks.statuses.${delivery.status}`) }}</td>
          <td>{{ delivery.attempts }}</td>
          <td>{{ delivery.error ?? "" }}</td>
        </tr>
      </tbody>
    </table>
  </section>
</template>
