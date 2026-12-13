# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16 : l'hôte pré-annonce une visite d'un type soumis à approbation ; son responsable l'ouvre
# dans « Approbations » et l'approuve ; l'invitation part alors au visiteur (job exécuté, e-mail reçu).
RSpec.describe "Approbation d'une visite (VIS-16)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults!.each { |t| t.update!(requires_approval: true) } }
    ActionMailer::Base.deliveries.clear
  end

  def run_queued(class_name)
    SolidQueue::Job.where(class_name: class_name, finished_at: nil).order(:id).each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
  end

  it "pré-annonce une visite à approuver, que le responsable approuve, puis l'invitation part au visiteur" do
    sign_in_through_ui("b.keller") # responsable projeté une première fois
    Capybara.reset_sessions!
    sign_in_through_ui("d.favre")
    click_link "Visites"
    click_link "Nouvelle visite"
    fill_in "Date", with: 3.days.from_now.to_date.iso8601
    within("[data-testid='visitors']") do
      find("input[aria-label='Nom']").fill_in(with: "Curie")
      find("input[aria-label='E-mail']").fill_in(with: "marie@radium.example")
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "En attente d'approbation")
    run_queued("NotificationDeliveryJob")
    expect(ActionMailer::Base.deliveries.map(&:subject)).to include(start_with("Visite à approuver"))

    Capybara.reset_sessions!
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Approbations" }
    within("[data-testid='approval']") do
      expect(page).to have_content("David Favre")
      click_button "Approuver"
    end
    expect(page).to have_css("[data-testid='approvals-empty']")
    run_queued("NotificationDeliveryJob")
    invitation = ActionMailer::Base.deliveries.find { |m| m.to == [ "marie@radium.example" ] }
    expect(invitation.subject).to start_with("Votre visite chez Acme SA")
  end
end
