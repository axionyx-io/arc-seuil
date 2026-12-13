# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-01, INT-02, INT-03, INT-11, VIS-15, ADM-01
# Refonte visuelle du 27/11, point 12 (trou C de l'audit de la démo) : sur l'instance de démonstration, l'écran
# Intégrations ne montre aucune clé technique, dit la messagerie remise dans la boîte de la démonstration (jamais
# « réel ») et la boîte Outlook simulée ; le formulaire d'invitation est mis en page, saisi dans le fuseau du site, et
# l'invitation déposée devient réellement une visite.
RSpec.describe "Démonstration : écran Intégrations lisible et invitation simulée jusqu'à la visite", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:raw_keys) do
    keys = Seuil::Adapters::DOMAINS.flat_map do |domain|
      Rails.root.glob("app/adapters/seuil/adapters/#{domain}/*.rb").map { |p| p.basename(".rb").to_s }.select { |n| Seuil::Adapters.known?(domain, n) }
    end
    (keys + %w[pkpass google_jwt demo_inbox demo_form messaging_fallback misconfigured unverified]).uniq
  end

  before do
    create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging).and_return("smtp")
    allow(Seuil.config).to receive(:dig).with(:adapters, :mailbox).and_return("none")
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging_fallback).and_return("smtp")
  end

  it "n'affiche aucune clé brute, dit la démonstration, et l'invitation saisie à l'heure du site devient une visite" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- écran entier puis parcours jusqu'à la visite
    sign_in_through_ui("b.keller")
    visit "/app#/admin/integrations"
    table = find("[data-testid='integrations'] table")
    cells = table.all("tbody td").map(&:text)
    expect(cells).not_to be_empty
    raw_keys.each do |key|
      expect(cells.grep(/(^|[\s(«])#{Regexp.escape(key)}([\s)».,]|$)/)).to eq([]), "clé brute « #{key} » à l'écran"
    end
    expect(find("[data-testid='messaging-fallback']").text).not_to match(/«\s*smtp\s*»/)
    within("tr[data-domain='messaging']") do
      expect(page).to have_content("boîte de réception de la démonstration")
      expect(page).to have_no_content("Système réel")
    end
    within("tr[data-domain='mailbox']") { expect(page).to have_content("ci-dessous").and have_no_content("Non relié") }

    start = 3.days.from_now.in_time_zone("Europe/Zurich").change(hour: 14, min: 30)
    within("[data-testid='demo-invitation']") do
      expect(page).to have_no_css("input[type='datetime-local']")
      expect(page).to have_css("label[for='demo-inv-time']", text: "Europe/Zurich")
      fill_in "Objet de la réunion", with: "Revue AUDIT simulée"
      # Saisie dans le champ natif : la date passe par la valeur ISO, quel que soit l'affichage de la langue.
      find_by_id("demo-inv-date").fill_in(with: start.to_date.iso8601)
      find_by_id("demo-inv-time").fill_in(with: "14:30")
      fill_in "Invité externe : nom", with: "Marie Curie"
      fill_in "Invité externe : e-mail", with: "marie@radium.example"
      expect(page).to have_css("[data-testid='demo-invitation-when']", text: I18n.l(start.to_date, format: "%-d %B %Y", locale: :fr))
      expect(page).to have_css("[data-testid='demo-invitation-when']", text: "14:30")
      # Mise en page : chaque libellé au-dessus de son champ, dans la même colonne.
      %w[demo-inv-subject demo-inv-date demo-inv-time demo-inv-duration demo-inv-name demo-inv-email].each do |id|
        label_box = page.evaluate_script("document.querySelector(\"label[for='#{id}']\").getBoundingClientRect().toJSON()")
        input_box = page.evaluate_script("document.getElementById('#{id}').getBoundingClientRect().toJSON()")
        expect(label_box["bottom"]).to be <= input_box["top"] + 1, "#{id} : libellé collé à côté du champ"
        expect((label_box["left"] - input_box["left"]).abs).to be < 2, id
      end
      click_button "Envoyer l'invitation simulée"
      within(".actions-row") { expect(page).to have_css("[data-testid='demo-invitation-sent']", text: "Visites") }
    end
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page do |pw|
      pw.screenshot(path: Rails.root.join("tmp/recette/captures/integrations-demo.png").to_s, fullPage: true, animations: "disabled")
    end
    expect(with_tenant(acme) { InboundInvitation.sole.starts_at }).to eq(start)

    within("nav.sidebar") { click_link "Visites" }
    within("[data-testid='invitations']") do
      expect(page).to have_content("Revue AUDIT simulée")
      click_button "Créer la visite"
    end
    within(find("[data-testid='proposed-guest']", text: "Marie Curie")) { click_button "Ajouter cet invité" }
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Marie Curie")
    visit_record = with_tenant(acme) { Visit.sole }
    expect(visit_record.scheduled_at).to eq(start)
    expect(visit_record.purpose).to eq("Revue AUDIT simulée")
  end
end
