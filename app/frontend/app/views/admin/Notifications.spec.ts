// Exigences couvertes : INT-03 (« Envois »), INT-12, NOT-07, URG-07, §7.5 (tour du CDC du 28/11, lot B) : phrase de démonstration contradictoire
// (B1) — — refonte visuelle 27/11, points 9 et 18. En démonstration, la
// ligne d'un SMS remis par e-mail garde son statut SMS habituel, ajoute la phrase « Démo : ce SMS est remis par e-mail. »,
// le relais réel (adresse masquée) ou le motif du repli (plafond atteint), et « Voir le SMS » ouvre l'aperçu façon
// téléphone (FocusPanel : focus, Échap) ; un SMS hors démonstration n'a ni aperçu ni contenu.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Notifications from "./Notifications.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const reminder = "Acme SA : rappel de votre visite le 28.11. 10:30, Acme — Lausanne.";
const base = {
  attempts: 1,
  error: null,
  created_at: "2026-11-27T20:30:00Z",
  sent_at: "2026-11-27T20:30:01Z",
};
const rows = [
  {
    ...base,
    template: "sms.visit_reminder",
    status: "sent",
    channel: "sms",
    recipient: "+41•••67",
    simulated: true,
    demo_sms: {
      body: reminder,
      relay: "relayed",
      relayed_to: "e•••@acme.example",
      time_zone: "Europe/Zurich",
    },
  },
  {
    ...base,
    template: "sms.wifi",
    status: "sent",
    channel: "sms",
    recipient: "+41•••21",
    simulated: true,
    demo_sms: { body: "Wi-Fi Acme-Guest", relay: "capped", relayed_to: null, time_zone: "Europe/Zurich" },
  },
  {
    ...base,
    template: "sms.evacuation",
    status: "sent",
    channel: "sms",
    recipient: "+41•••22",
    simulated: true,
  },
];

function mountView() {
  vi.mocked(api).mockResolvedValue({
    notifications: structuredClone(rows),
    more: false,
    counts: { sent: 3 },
  });
  return mount(Notifications, { attachTo: document.body, global: { plugins: [createAppI18n("fr")] } });
}

describe("Envois : SMS de démonstration remis par e-mail", () => {
  // INT-12, NOT-07, §7.5 (tour du CDC du 28/11, lot B) : ligne « adresse hors liste » sans contradiction avec la copie
  // partie dans la boîte de démonstration.
  it("adresse hors de la liste blanche : copie dans la boîte de démonstration, pas de relais réel, une seule phrase", async () => {
    vi.mocked(api).mockResolvedValue({
      notifications: [
        {
          ...base,
          template: "sms.visit_reminder",
          status: "sent",
          channel: "sms",
          recipient: "+41•••67",
          simulated: true,
          demo_sms: { body: reminder, relay: "not_listed", relayed_to: null, time_zone: "Europe/Zurich" },
        },
        {
          ...base,
          template: "sms.visit_reminder",
          status: "queued",
          sent_at: null,
          channel: "sms",
          recipient: "+41•••68",
          simulated: true,
          demo_sms: { body: reminder, relay: null, relayed_to: null, time_zone: "Europe/Zurich" },
        },
      ],
      more: false,
      counts: { sent: 1, queued: 1 },
    });
    const wrapper = mount(Notifications, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    const lines = wrapper.findAll("tbody tr");
    expect(lines[0].findAll(".sms-demo").map((n) => n.text())).toEqual([
      "Démo : copie envoyée à la boîte de démonstration ; pas de relais réel (adresse hors de la liste blanche).",
    ]);
    expect(lines[1].findAll(".sms-demo").map((n) => n.text())).toEqual([
      "Démo : ce SMS partira en copie dans la boîte de démonstration.",
    ]);
    expect(wrapper.text()).not.toContain("Visible ici seulement");
    wrapper.unmount();
  });

  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("garde le statut SMS, ajoute la phrase de démonstration et le relais ; rien pour un SMS hors démonstration", async () => {
    const wrapper = mountView();
    await flushPromises();
    const lines = wrapper.findAll("tbody tr");
    // Relecture d'Axionyx du 28/11 01h25 : « Envoyé » puis « Visible ici seulement » se contredisaient ; une ligne SMS
    // de démonstration dit son statut réel : « Remis par e-mail » (relais parti) ou « Copie de démonstration ».
    expect(lines[0].text()).toContain("Remis par e-mail");
    expect(lines[1].text()).toContain("Copie de démonstration");
    expect(lines[0].text()).not.toContain("Envoyé");
    expect(lines[1].text()).not.toContain("Envoyé");
    expect(lines[2].text()).toContain("Envoyé"); // SMS hors démonstration : statut habituel
    // Tour du CDC du 28/11 (lot B, B1) : une seule phrase vraie par ligne (copie dans la boîte de démonstration, puis le
    // sort du relais réel) ; plus de « remis par e-mail » suivi de « Visible ici seulement ».
    expect(lines[0].find("[data-testid='sms-demo-note']").text()).toBe(
      "Démo : copie envoyée à la boîte de démonstration ; relais réel par e-mail à e•••@acme.example.",
    );
    expect(lines[1].find("[data-testid='sms-demo-note']").text()).toBe(
      "Démo : copie envoyée à la boîte de démonstration ; pas de relais réel (plafond du jour atteint).",
    );
    expect(lines[0].findAll(".sms-demo")).toHaveLength(1);
    expect(wrapper.text()).not.toContain("Visible ici seulement");
    expect(wrapper.text()).not.toContain("ce SMS est remis par e-mail");
    expect(lines[0].find("[data-action='show-sms']").text()).toBe("Voir le SMS");
    expect(lines[2].find("[data-action='show-sms']").exists()).toBe(false);
    expect(lines[2].find("[data-testid='simulated']").exists()).toBe(true);
    expect(wrapper.text()).not.toContain("Wi-Fi Acme-Guest"); // pas de contenu avant l'aperçu
    wrapper.unmount();
  });

  // (ordre d'Axionyx du 28/11, lot C) : quota d'e-mails du jour atteint, ni copie ni relais réel.
  it("quota d'e-mails atteint : « Non remis (quota du jour) », jamais « Copie de démonstration »", async () => {
    vi.mocked(api).mockResolvedValue({
      notifications: [
        {
          ...base,
          template: "sms.visit_reminder",
          status: "sent",
          channel: "sms",
          recipient: "+41•••67",
          simulated: true,
          demo_sms: { body: reminder, relay: "quota", relayed_to: null, time_zone: "Europe/Zurich" },
        },
      ],
      more: false,
      counts: { sent: 1 },
    });
    const wrapper = mount(Notifications, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    const line = wrapper.find("tbody tr");
    expect(line.text()).toContain("Non remis (quota du jour)");
    expect(line.text()).not.toContain("Copie de démonstration");
    expect(line.find("[data-testid='sms-demo-note']").text()).toBe(
      "Démo : quota d'e-mails du jour atteint ; ni copie dans la boîte de démonstration, ni relais réel.",
    );
    wrapper.unmount();
  });

  it("« Voir le SMS » ouvre l'aperçu téléphone (numéro masqué, heure du site, texte complet), Échap le ferme", async () => {
    const wrapper = mountView();
    await flushPromises();
    await wrapper.findAll("[data-action='show-sms']")[0].trigger("click");
    const preview = wrapper.find("[data-testid='sms-preview']");
    expect(preview.exists()).toBe(true);
    expect(document.activeElement).toBe(preview.element);
    expect(preview.find("[data-testid='sms-bubble']").text()).toBe(reminder);
    expect(preview.text()).toContain("+41•••67");
    expect(preview.text()).toContain("21:30");
    expect(preview.find("[data-testid='sms-preview-note']").text()).toBe(
      "Démo : copie envoyée à la boîte de démonstration ; relais réel par e-mail à e•••@acme.example.",
    );
    await preview.trigger("keydown", { key: "Escape" });
    expect(wrapper.find("[data-testid='sms-preview']").exists()).toBe(false);
    wrapper.unmount();
  });
});

// Refonte visuelle du 27/11 (point 21 « rien de technique affiché ») : la colonne Motif dit l'échec en mots ; le code
// technique (nom de classe, code interne) ne reste qu'en infobulle pour l'exploitation.
describe("Envois : motif d'échec lisible", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    ["Net::SMTPAuthenticationError", "Le serveur de messagerie a refusé l'envoi"],
    ["Net::ReadTimeout", "Le serveur de messagerie n'a pas répondu"],
    ["périmé", "Trop tard pour être envoyé"],
    ["destinataire sans adresse", "Destinataire sans adresse"],
    ["sms_unlinked", "Aucune passerelle SMS reliée"],
    ["NoMethodError", "Échec de l'envoi"],
  ])("motif %s → « %s… », jamais le code brut à l'écran", async (code, label) => {
    vi.mocked(api).mockResolvedValue({
      notifications: [
        {
          ...base,
          template: "host_mailer.visitor_arrived",
          status: "failed",
          channel: "email",
          recipient: "m•••@acme.example",
          simulated: false,
          error: code,
        },
      ],
      more: false,
      counts: { failed: 1 },
    });
    const wrapper = mount(Notifications, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    const cell = wrapper.find("[data-testid='failure-reason']");
    expect(cell.text()).toContain(label);
    expect(cell.text()).not.toContain(code === "destinataire sans adresse" ? "§" : code);
    expect(cell.attributes("title")).toBe(code);
    wrapper.unmount();
  });
});

// Relecture d'Axionyx du 28/11 01h25 (capture de la démo) : « 28/11/2026 00:11 » pour une ligne créée à 01h11 heure suisse.
// Les heures du back-office s'affichent dans le fuseau de l'entité (son site par défaut), jamais celui du navigateur.
describe("Envois : heure dans le fuseau de l'entité", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("affiche 01:11 (Europe/Zurich) pour une ligne créée à 00:11 UTC, quel que soit le fuseau du navigateur", async () => {
    vi.mocked(api).mockResolvedValue({
      notifications: [
        {
          ...base,
          created_at: "2026-11-28T00:11:00Z",
          template: "host_mailer.visitor_arrived",
          status: "sent",
          channel: "email",
          recipient: "m•••@acme.example",
          simulated: false,
        },
      ],
      more: false,
      counts: { sent: 1 },
    });
    const wrapper = mount(Notifications, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    const cell = wrapper.find("tbody tr td").text();
    expect(cell).toContain("01:11");
    expect(cell).not.toContain("00:11");
    wrapper.unmount();
  });
});

// (ordre d'Axionyx du 28/11, lot C) : en démonstration, l'e-mail tel que reçu se lit depuis « Envois »
// (« Voir l'e-mail », FocusPanel : focus, Échap) ; une ligne sans contenu (hors démonstration) n'a pas de bouton.
describe("Envois : e-mails de démonstration lisibles", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  const mailRows = [
    {
      ...base,
      template: "visitor_mailer.invitation",
      status: "sent",
      channel: "email",
      recipient: "m•••@radium.example",
      simulated: false,
      demo_mail: {
        subject: "Votre visite chez Acme SA le 29 novembre 2026",
        text: "Bonjour Marie Curie,\n\nDavid Favre vous attend chez Acme SA.",
        attachments: [{ filename: "invitation.ics", type: "text/calendar" }],
        time_zone: "Europe/Zurich",
      },
    },
    {
      ...base,
      template: "host_mailer.visitor_arrived",
      status: "sent",
      channel: "email",
      recipient: "d•••@acme.example",
      simulated: false,
    },
  ];

  it("« Voir l'e-mail » ouvre l'e-mail tel que reçu (objet, texte, pièces jointes), Échap le ferme", async () => {
    vi.mocked(api).mockResolvedValue({
      notifications: structuredClone(mailRows),
      more: false,
      counts: { sent: 2 },
    });
    const wrapper = mount(Notifications, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    const lines = wrapper.findAll("tbody tr");
    expect(lines[1].find("[data-action='show-mail']").exists()).toBe(false);
    expect(wrapper.text()).not.toContain("David Favre vous attend"); // pas de contenu avant l'aperçu
    await lines[0].get("[data-action='show-mail']").trigger("click");
    const panel = wrapper.get("[data-testid='mail-preview']");
    expect(document.activeElement).toBe(panel.element);
    expect(panel.get("[data-testid='mail-subject']").text()).toBe(
      "Votre visite chez Acme SA le 29 novembre 2026",
    );
    expect(panel.get("[data-testid='mail-text']").text()).toContain("David Favre vous attend chez Acme SA.");
    expect(panel.get("[data-testid='mail-attachments']").text()).toContain("invitation.ics (text/calendar)");
    expect(panel.text()).toContain("m•••@radium.example");
    expect(panel.get("[data-testid='mail-preview-note']").text()).toContain("en démonstration seulement");
    await panel.trigger("keydown", { key: "Escape" });
    expect(wrapper.find("[data-testid='mail-preview']").exists()).toBe(false);
    wrapper.unmount();
  });

  // Lot fix2 (contrôle d'Axionyx sur la démo d47b31f8 ; retour d'Axionyx 19h37) : jamais une URL, jamais un lien
  // navigable : les liens personnels du visiteur sont des boutons désactivés (même libellé, info-bulle, texte accessible),
  // sans href ; une ancienne ligne sans blocs montre « un lien » au même format.
  it("liens du visiteur non navigables, aucune URL ni href, ancienne ligne comprise", async () => {
    const note = "Lien personnel du visiteur, non ouvert depuis l'administration";
    const rowsWithLinks = [
      {
        ...mailRows[0],
        demo_mail: {
          subject: "Votre visite chez Acme SA le 29 novembre 2026",
          attachments: [],
          time_zone: "Europe/Zurich",
          blocks: [
            { parts: [{ text: "Un empêchement ? " }, { label: "Annuler ma venue", link: true }] },
            { parts: [{ alt: "QR code d'arrivée" }] },
          ],
        },
      },
      {
        ...mailRows[0],
        demo_mail: {
          subject: "Votre visite chez Acme SA le 29 novembre 2026",
          attachments: [],
          time_zone: "Europe/Zurich",
          text: "Un empêchement ?\n[[lien]] et https://seuil.example/visit/xyz",
        },
      },
    ];
    vi.mocked(api).mockResolvedValue({
      notifications: structuredClone(rowsWithLinks),
      more: false,
      counts: { sent: 2 },
    });
    const wrapper = mount(Notifications, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    const lines = wrapper.findAll("tbody tr");
    await lines[0].get("[data-action='show-mail']").trigger("click");
    let panel = wrapper.get("[data-testid='mail-text']");
    expect(panel.text()).not.toContain("http");
    expect(panel.findAll("a")).toHaveLength(0);
    expect(panel.findAll("[href]")).toHaveLength(0);
    const button = panel.get("[data-testid='mail-link']");
    expect(button.text()).toBe("Annuler ma venue");
    expect(button.attributes("disabled")).toBeDefined();
    expect(button.attributes("title")).toBe(note);
    expect(button.attributes("aria-label")).toBe(`Annuler ma venue — ${note}`);
    expect(panel.get("[data-testid='mail-image']").text()).toBe("Image : QR code d'arrivée");
    await wrapper.get("[data-testid='mail-preview']").trigger("keydown", { key: "Escape" });
    await lines[1].get("[data-action='show-mail']").trigger("click");
    panel = wrapper.get("[data-testid='mail-text']");
    expect(panel.text()).not.toContain("http");
    expect(panel.text()).not.toContain("[[lien]]");
    expect(panel.findAll("[href]")).toHaveLength(0);
    expect(panel.findAll("[data-testid='mail-link']").map((b) => b.text())).toEqual(["un lien", "un lien"]);
    wrapper.unmount();
  });
});
