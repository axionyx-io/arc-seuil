# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-06 : l'administrateur programme un export hebdomadaire depuis l'écran Statistiques ; le job
# envoie l'e-mail avec le lien ; le lien, suivi avec la session du navigateur, rend le fichier CSV (lu).
RSpec.describe "Statistiques : export programmé (STA-06)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    ActionMailer::Base.deliveries.clear
  end

  it "programme un export chaque semaine, reçoit le lien par e-mail et télécharge le CSV avec sa session" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Statistiques" }
    within("[data-testid='scheduled-exports']") do
      select "Chaque semaine", from: "Fréquence"
      click_button "Programmer l'export"
      expect(page).to have_css("[data-testid='scheduled-export']", text: "Chaque semaine")
    end
    with_tenant(acme) { ScheduledExportsJob.perform_now(today: Date.current.beginning_of_week) }
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob").find_each { |job| ActiveJob::Base.execute(job.arguments) }
    mail = ActionMailer::Base.deliveries.sole
    expect(mail.attachments).to be_empty
    url = mail.text_part.decoded[%r{https?://\S+/app/export_links\S+}]
    body = page.driver.with_playwright_page do |pw|
      response = pw.context.request.get(URI.join(page.current_url, URI(url).request_uri).to_s)
      [ response.status, response.text ]
    end
    expect(body.first).to eq(200)
    expect(body.last.lines.first).to include(I18n.t("exports.statistics.headers", locale: :fr).first)
  end
end
