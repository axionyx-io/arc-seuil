# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-03, NOT-01, NOT-02, VIS-03, VIS-04 (ordre d'Axionyx du 28/11, lot C).
# Sur la démo, le présentateur ne pouvait lire aucun e-mail (boîte de démonstration interne). De l'écran à l'effet :
# l'invitation part (job exécuté, e-mail reçu), puis « Envois » → « Voir l'e-mail » montre l'e-mail tel que reçu (objet et
# texte identiques à l'e-mail remis) dans un FocusPanel (focus, Échap, retour au bouton). Hors démonstration : aucun bouton.
# Captures dans tmp/recette/captures.
RSpec.describe "Démonstration : e-mails lisibles depuis Envois", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before { map_groups!(acme) }

  after { SolidQueue::Job.where(class_name: "NotificationDeliveryJob").delete_all }

  def invitation_delivered!
    participation = with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
    end
    with_tenant(acme) do
      Notifier.email(mailer: "VisitorMailer", action: "invitation", to: "marie@radium.example", locale: "fr", visit: participation.visit,
                     params: { visit_visitor: participation })
    end
    job = SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).sole
    job.update!(finished_at: Time.current)
    ActiveJob::Base.execute(job.arguments)
    ActionMailer::Base.deliveries.sole
  end

  def capture(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/#{name}.png").to_s, animations: "disabled", fullPage: true) }
  end

  it "en démonstration : « Voir l'e-mail » montre l'invitation telle que reçue" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    mail = invitation_delivered!
    sign_in_through_ui("b.keller")
    visit "/app#/admin/notifications"
    row = find("tr", text: "m•••@radium.example")
    row.click_button("Voir l'e-mail")
    preview = find("[data-testid='mail-preview']")
    expect(preview).to have_css("[data-testid='mail-subject']", text: mail.subject)
    first_line = mail.text_part.decoded.lines.first.strip
    expect(preview.find("[data-testid='mail-text']").text).to include(first_line)
    expect(preview).to have_text("Démo : e-mail tel que reçu")
    expect(page.evaluate_script("document.activeElement.dataset.testid")).to eq("mail-preview")
    expect_accessible("envois, e-mail de démonstration tel que reçu")
    capture("demo-mail-envois-apercu")
    page.send_keys(:escape)
    expect(page).to have_no_css("[data-testid='mail-preview']")
    expect(page.evaluate_script("document.activeElement.textContent.trim()")).to eq("Voir l'e-mail")
  end

  # Lot fix2 (contrôle d'Axionyx sur la démo d47b31f8, 28/11) : « Voir l'e-mail » montrait la partie TEXTE, URL brutes en
  # clair. L'e-mail se présente comme reçu (libellés, QR mentionné, jamais une URL nue, CSP respectée). Retour d'Axionyx
  # 19h37 : les liens sont PERSONNELS au visiteur (jetons) ; depuis l'administration ils ne s'ouvrent jamais (l'admin
  # annulerait ou signerait à sa place) : boutons désactivés, même libellé, info-bulle et texte accessible, AUCUN href.
  it "en démonstration : l'invitation se lit comme reçue, liens du visiteur non navigables, aucune URL, CSP respectée" do
    collector = "window.__csp = []; document.addEventListener('securitypolicyviolation', (e) => window.__csp.push(e.violatedDirective));"
    page.driver.with_playwright_page { |pw| pw.context.add_init_script(script: collector) }
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    invitation_delivered!
    sign_in_through_ui("b.keller")
    visit "/app#/admin/notifications"
    find("tr", text: "m•••@radium.example").click_button("Voir l'e-mail")
    preview = find("[data-testid='mail-preview']")
    expect(preview).to have_text("Bonjour Marie Curie,").and have_css("[data-testid='mail-image']", text: "QR code d'arrivée")
    expect([ preview.text.include?("http"), preview.has_no_css?("a"), preview.has_no_css?("[href]") ]).to eq([ false, true, true ])
    cancel = preview.find("button[data-testid='mail-link']", text: "Annuler ma venue")
    note = "Lien personnel du visiteur, non ouvert depuis l'administration"
    expect([ cancel.disabled?, cancel[:title], cancel[:"aria-label"] ]).to eq([ true, note, "Annuler ma venue — #{note}" ])
    expect(preview).to have_css("button[data-testid='mail-link'][disabled]", text: "Choisir les SMS")
    expect(page.evaluate_script("window.__csp")).to eq([])
    expect(page.html).not_to include("/visit/")
    expect_accessible("envois, e-mail de démonstration présenté comme reçu, liens non navigables")
    capture("demo-mail-envois-comme-recu")
  end

  it "hors démonstration : aucune ligne n'a « Voir l'e-mail »" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(false)
    invitation_delivered!
    sign_in_through_ui("b.keller")
    visit "/app#/admin/notifications"
    expect(page).to have_css("tr", text: "m•••@radium.example")
    expect(page).to have_no_button("Voir l'e-mail")
  end
end
