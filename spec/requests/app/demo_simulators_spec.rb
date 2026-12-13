# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-07, NOT-07, INT-12, NOT-05, NOT-06, INT-10
# Audit neutre du 26/11 (11 ROUGE « aucune version simulée dans la démo ») : sur l'instance de démonstration
# (production + SEUIL_DEMO_MODE=1), les adaptateurs simulés étaient affichés « Simulation » mais refusés à l'usage
# (« SMS non disponible : la passerelle SMS n'est pas reliée »). Ils sont désormais exerçables, et chaque envoi simulé
# est marqué comme tel (« Envois », écran d'urgence) : jamais présenté comme un vrai message. Une production SANS le mode
# démonstration refuse toujours toute simulation.
RSpec.describe "Simulateurs exerçables sur l'instance de démonstration", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }

  def present!(last_name, phone)
    with_tenant(acme) do
      visit = create(:visit, site: hall)
      visitor = create(:visitor, last_name: last_name, phone: phone)
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true)
      create(:check_in, visit: visit, site: hall, visitor: visitor)
    end
  end

  def run_jobs(name) = SolidQueue::Job.where(class_name: name, finished_at: nil).each { |j| ActiveJob::Base.execute(j.arguments) && j.update!(finished_at: Time.current) }

  def production!(demo:)
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Seuil::Demo).to receive_messages(enabled?: demo, verified?: demo) # entités contrôlées fictives (Seuil::Demo.check!)
  end

  before do
    map_groups!(acme)
    present!("Curie", "079 123 45 67")
  end

  it "démonstration : SMS d'évacuation proposé, envoyé au simulateur, marqué « simulé » à l'écran et dans « Envois »" do
    production!(demo: true)
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body).to include("sms_available" => true, "sms_simulated" => true)

    post "/app/evacuations", params: { site: hall.public_id, drill: false }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response).to have_http_status(:ok), response.body
    run_jobs("EvacuationSmsJob")
    row = with_tenant(acme) { Notification.where(channel: "sms").sole }
    expect([ row.recipient, row.simulated, row.status ]).to eq([ "+41791234567", true, "sent" ])

    sign_in("b.keller")
    get "/app/admin/notifications", as: :json
    sms = response.parsed_body["notifications"].find { |n| n["channel"] == "sms" }
    expect(sms).to include("simulated" => true, "recipient" => "+41•••67", "template" => "sms.evacuation")
  end

  # Revue sécurité du 27/11 (LOW 4) : le mode démonstration ne suffit pas, il faut des entités fictives contrôlées
  # (Seuil::Demo.check!), aussi dans un worker sans requête HTTP : une entité réelle présente l'interdit.
  it "mode démonstration sur des entités non contrôlées : aucune simulation" do
    create(:tenant, slug: "vraie-entreprise", name: "Vraie Entreprise SA") # avant le mode démonstration (qui la refuserait)
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    Seuil::Demo.reset! # aucun contrôle gardé d'un autre exemple
    expect(Seuil::Adapters.simulation_refused?).to be(true)
    expect(Seuil::Adapters.deliverable?(:sms, tenant: acme)).to be(false)
  ensure
    Seuil::Demo.reset!
  end

  it "production sans mode démonstration : toujours aucun SMS simulé (garde inchangée)" do
    production!(demo: false)
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body).to include("sms_available" => false, "sms_simulated" => false)
  end

  it "démonstration : Teams simulé proposé dans « Mes notifications » et avis d'arrivée marqué « simulé »" do
    production!(demo: true)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :teams).and_return("fake")
    sign_in("d.favre")
    get "/app/preferences", as: :json
    expect(response.parsed_body["preferences"] || response.parsed_body).to include("teams_available" => true, "teams_mode" => "simulated")
    host = User.find_by!(login: "d.favre")
    with_tenant(acme) do
      visit = create(:visit, site: hall, host_user: host)
      Notifier.teams(template: "teams.visitor_arrived", user: host, locale: "fr", visit: visit, params: {})
    end
    expect(with_tenant(acme) { Notification.where(channel: "teams").sole.simulated }).to be(true)
  end
end
