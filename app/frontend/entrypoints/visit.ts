// Pages publiques /visit/:token (ADR-0009, ADR-0019).
// Police du langage visuel de bobine (ADR-0027), auto-hébergée (CSP font-src 'self').
import "@fontsource/roboto-condensed/400.css";
import "@fontsource/roboto-condensed/700.css";
import { createApp } from "vue";
import App from "@/visit/App.vue";
import { readContext } from "@/lib/context";
import { setLostResponseMessage, setThrottledMessage } from "@/lib/api";
import { createAppI18n } from "@/lib/i18n";
import type { VisitContext } from "@/visit/types";

const context = readContext<VisitContext>("visit");
const i18n = createAppI18n(context.locale);
setLostResponseMessage((i18n.global as unknown as { t: (key: string) => string }).t("common.response_lost"));
// Refus par débit (429, lot RELIQUAT R1) : délai donné par le serveur, jamais inventé.
setThrottledMessage((minutes) => {
  const { t } = i18n.global as unknown as { t: (key: string, values?: Record<string, unknown>) => string };
  return minutes === undefined ? t("common.throttled") : t("common.throttled_minutes", { minutes });
});
createApp(App, { context }).use(i18n).mount("#visit");
