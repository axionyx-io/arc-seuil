# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-06
# Simulation démo, consigne d'Axionyx du 27/11 : depuis l'écran Statistiques (mode démonstration), « Envoyer maintenant »
# fait partir l'export programmé ; l'e-mail reçu est marqué démonstration et son lien rend le CSV (lu).
RSpec.describe "Démonstration : export programmé envoyé maintenant, de l'écran au fichier", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    ActionMailer::Base.deliveries.clear
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    Seuil::Demo.reset!
  end

  after { Seuil::Demo.reset! }

  it "envoie l'export tout de suite, e-mail marqué démonstration, lien qui rend le CSV" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Statistiques" }
    within("[data-testid='scheduled-exports']") do
      select "Chaque semaine", from: "Fréquence"
      click_button "Programmer l'export"
      click_button "Envoyer maintenant (démonstration)"
      expect(page).to have_css("[data-testid='scheduled-export'] [data-testid='action-feedback']", text: "Envoi anticipé (démonstration)")
    end
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob").find_each { |job| ActiveJob::Base.execute(job.arguments) }
    mail = ActionMailer::Base.deliveries.sole
    expect(mail.text_part.decoded).to include("Envoi anticipé à la demande (démonstration)")
    url = mail.text_part.decoded[%r{https?://\S+/app/export_links\S+}]
    body = page.driver.with_playwright_page do |pw|
      response = pw.context.request.get(URI.join(page.current_url, URI(url).request_uri).to_s)
      [ response.status, response.text ]
    end
    expect(body.first).to eq(200)
    expect(body.last.lines.first).to include(I18n.t("exports.statistics.headers", locale: :fr).first)
  end
end
