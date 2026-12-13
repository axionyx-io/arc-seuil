# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, REC-04, URG-01, URG-05, DISP-02, DISP-03 (résilience : pannes internes)
# File de tâches injoignable (base « queue » à part) et base qui refuse les écritures (disque plein, réplique en lecture
# seule) : ce qui doit tenir, c'est la liste d'urgence ; une arrivée qui ne peut pas s'écrire ne doit jamais se croire
# enregistrée.
RSpec.describe "Résilience : pannes internes (file de tâches, base en lecture seule)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let!(:delivery) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" } } }
  let(:answers) { { first_name: "Marie", last_name: "Curie", company: "Radium SA" } }

  def arrive
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: answers }
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  after { SolidQueue::Job.delete_all }

  it "file de tâches injoignable : l'arrivée est enregistrée et le visiteur est sur la liste d'urgence" do
    allow(ActiveJob::Base.queue_adapter).to receive(:enqueue).and_raise(ActiveRecord::ConnectionNotEstablished, "queue")
    allow(ActiveJob::Base.queue_adapter).to receive(:enqueue_at).and_raise(ActiveRecord::ConnectionNotEstablished, "queue")
    arrive
    expect(response).to have_http_status(:created)
    sign_in("a.martin")
    get "/app/emergency", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "Marie Curie" ])
  end

  it "base en lecture seule : la liste d'urgence reste servie en JSON et en PDF (y compris la copie hors ligne)" do
    arrive
    sign_in("a.martin")
    get "/app/emergency", params: { site: site.public_id }, as: :json # session déjà ouverte sur l'entité avant la panne
    ActiveRecord::Base.while_preventing_writes do
      get "/app/emergency", params: { site: site.public_id }, as: :json
      expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "Marie Curie" ])
      get "/app/emergency.pdf", params: { site: site.public_id }
      expect([ response.status, response.media_type ]).to eq([ 200, "application/pdf" ])
      get "/app/emergency.pdf", params: { site: site.public_id, offline: 1 }
      expect([ response.status, response.media_type ]).to eq([ 200, "application/pdf" ])
    end
  end

  it "base en lecture seule : une arrivée n'est jamais dite enregistrée (erreur, aucune trace partielle)" do
    expect { ActiveRecord::Base.while_preventing_writes { arrive } }.to raise_error(ActiveRecord::ReadOnlyError) # 500 en production
    with_tenant(acme) { expect([ CheckIn.count, Visit.count ]).to eq([ 0, 0 ]) }
  end

  it "audit impossible pendant l'export : le PDF part, l'échec est journalisé sans donnée personnelle" do
    arrive
    sign_in("a.martin")
    allow(Seuil::Audit).to receive(:record).and_call_original
    allow(Seuil::Audit).to receive(:record).with("export.created", any_args).and_raise(ActiveRecord::StatementInvalid, "table is full")
    logs = []
    allow(Rails.logger).to receive(:error).and_wrap_original { |original, message| logs << message.to_s; original.call(message) }
    get "/app/emergency.pdf", params: { site: site.public_id }
    expect([ response.status, response.media_type ]).to eq([ 200, "application/pdf" ])
    failed = logs.map { |line| JSON.parse(line) rescue nil }.compact.find { |e| e["event"] == "audit.write_failed" }
    expect(failed).to include("action" => "export.created", "site" => site.public_id, "rows" => 1)
    expect(logs.join).not_to include("Marie", "Curie", "a.martin")
  end
end
