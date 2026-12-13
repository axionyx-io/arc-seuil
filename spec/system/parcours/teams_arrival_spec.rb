# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-06 (notification d'arrivée dans Microsoft Teams), INT-10 (Teams, ici simulé), NOT-05
# (préférence choisie dans « Mes notifications »). De l'écran au message reçu : préférence cochée à l'écran, arrivée
# enregistrée, job de remise exécuté comme par la file.
RSpec.describe "Parcours : avis d'arrivée dans Teams (NOT-06)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def run_queued(class_name)
    SolidQueue::Job.where(class_name: class_name, finished_at: nil).order(:id).each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
  end

  it "coche Microsoft Teams dans « Mes notifications », puis reçoit l'avis d'arrivée de son visiteur dans Teams" do
    sign_in_through_ui("d.favre")
    find("[data-testid='account-menu']").click
    click_link "Mes notifications"
    check "Microsoft Teams"
    expect(page).to have_css("[data-testid='action-feedback']", text: "Modifications enregistrées") # à côté de la case
    host = User.find_by!(login: "d.favre")
    expect(with_tenant(acme) { NotificationPreference.find_by!(user: host).teams }).to be(true)

    with_tenant(acme) do
      visit = create(:visit, site: site, host_user: host)
      check_in = create(:check_in, visit: visit, site: site, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA"))
      ArrivalRecorder.after_arrival!(check_in)
    end
    run_queued("TeamsDeliveryJob")
    message = Seuil::Adapters::Teams::Fake.deliveries.sole
    expect(message[:recipient]).to eq(host.email)
    expect(message[:text]).to include("Marie Curie", "Acme — siège")
  end
end
