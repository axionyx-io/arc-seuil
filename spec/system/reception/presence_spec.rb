# frozen_string_literal: true

require "rails_helper"

# REC-02 / PERF-04 : une arrivée apparaît dans la vue « Sur site » ouverte, sans rechargement, en moins de 5 s ; un
# départ la retire. Médiane de 5 mesures versée à la recette (tmp/recette/perf04.json).
RSpec.describe "Réception : qui est sur site, en temps réel (REC-02, PERF-04)", :realtime, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.last } }

  before { map_groups!(acme) }

  def arrival!(name)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: Time.current)
      participation = create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: name))
      check_in = ArrivalRecorder.announced!(participation, site: site, origin: "desk")
      ArrivalRecorder.after_arrival!(check_in)
      check_in
    end
  end

  it "affiche une arrivée en moins de 5 s sans recharger, par le WebSocket, et retire un départ" do
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Sur site" } # menu principal (l'accueil a aussi ces actions)
    expect(page).to have_css("[data-testid='presence-count'][data-live='true']", wait: 10)
    durations = 5.times.map do |i|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      arrival!("Mesure#{i}")
      expect(page).to have_css("[data-testid='presence-rows']", text: "Marie Mesure#{i}", wait: 5)
      ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    end
    expect(durations.max).to be < 5000
    FileUtils.mkdir_p(Rails.root.join("tmp/recette"))
    File.write(Rails.root.join("tmp/recette/perf04.json"), JSON.pretty_generate(durations_ms: durations, median_ms: durations.sort[2]))

    check_in = with_tenant(acme) { CheckIn.joins(:visitor).order(:id).first }
    with_tenant(acme) do
      ArrivalRecorder.depart!(check_in.lock!, origin: "desk")
      ArrivalRecorder.after_departure!(check_in)
    end
    expect(page).to have_no_css("[data-testid='presence-rows']", text: "Marie Mesure0", wait: 5)
    expect(page).to have_css("[data-testid='presence-count'][data-live='true']")
  end
end
