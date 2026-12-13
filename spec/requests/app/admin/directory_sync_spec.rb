# frozen_string_literal: true

require "rails_helper"

# Écran « Annuaire » (INT-01) : état de la dernière passe et passe à la demande, administrateur seulement.
RSpec.describe "Synchronisation de l'annuaire à la demande (INT-01)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before { map_groups!(acme) }

  def queued_jobs
    SolidQueue::Job.where(class_name: "DirectorySyncJob", finished_at: nil)
  end

  after { queued_jobs.delete_all }

  it "met en file une passe pour l'administrateur, une seule par 5 minutes et par entité, et la journalise", :frozen_clock do
    sign_in("b.keller")
    post "/app/admin/directory_sync", as: :json
    expect(response).to have_http_status(:accepted)
    expect(queued_jobs.count).to eq(1)
    post "/app/admin/directory_sync", as: :json
    expect(response).to have_http_status(:too_many_requests)
    expect(queued_jobs.count).to eq(1)
    delete "/app/session"
    map_groups!(globex)
    sign_in("f.dubois", slug: "globex") # une autre entité n'est pas bloquée par la demande d'Acme
    post "/app/admin/directory_sync", as: :json
    expect(response).to have_http_status(:accepted)
    requested = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "directory.sync_requested" }
    expect(requested.map { |e| e.after_data["forced"] }).to eq([ false ])
  end

  describe "passe forcée après un arrêt du garde-fou (G5 PC1)" do
    before do
      4.times do |i| # comptes d'Acme absents de l'annuaire : la passe s'arrête, Acme est touchée
        user = create(:user, login: "agent#{i}", ad_guid: "a-#{i}")
        with_tenant(acme) { create(:role_assignment, user: user, role: Role.built_in.find_by!(key: "host")) }
      end
      partial = Seuil::Adapters::Directory::Fake.new.people.values
      CrossTenant::DirectorySync.run(directory: Seuil::Adapters::Directory::Fake.new(people: partial.index_by(&:login)))
    end

    it "refuse de forcer sans arrêt préalable, et à l'administrateur de Globex quand Acme est touchée" do
      map_groups!(globex)
      sign_in("f.dubois", slug: "globex")
      get "/app/admin/directory_sync", as: :json
      expect(response.parsed_body).to include("can_force" => false)
      post "/app/admin/directory_sync", params: { force: true }, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(queued_jobs.count).to eq(0)
    end

    it "laisse forcer l'administrateur d'Acme, avec sa portée transmise au job" do
      sign_in("b.keller")
      get "/app/admin/directory_sync", as: :json
      expect(response.parsed_body["last_run"]["data"]).to include("reason" => "guard", "affected_tenants" => [ acme.public_id ])
      expect(response.parsed_body).to include("can_force" => true)
      post "/app/admin/directory_sync", params: { force: true }, as: :json
      expect(response.parsed_body).to eq("queued" => true, "forced" => true)
      expect(queued_jobs.last.arguments.to_s).to include("authorized_tenant_ids", acme.id.to_s)
    end
  end

  it "rend la dernière passe (compteurs seulement) après une synchronisation" do
    CrossTenant::DirectorySync.run(directory: Seuil::Adapters::Directory::Fake.new)
    sign_in("b.keller")
    get "/app/admin/directory_sync", as: :json
    last = response.parsed_body["last_run"]
    expect(last["action"]).to eq("directory.synced")
    expect(last["data"].keys).to contain_exactly("seen", "created", "updated", "reactivated", "deactivated", "conflicts", "trigger", "forced")
  end

  it "refuse la réception, la sécurité et l'hôte (403)" do
    %w[a.martin c.rossi d.favre].each do |login|
      sign_in(login)
      get "/app/admin/directory_sync", as: :json
      expect(response).to have_http_status(:forbidden)
      post "/app/admin/directory_sync", as: :json
      expect(response).to have_http_status(:forbidden)
      delete "/app/session"
    end
    expect(queued_jobs.count).to eq(0)
  end

  it "ferme l'accès d'un compte désactivé par la synchronisation, même avec une session ouverte" do
    user = sign_in("b.keller")
    user.update!(active: false)
    get "/app/admin/directory_sync", as: :json
    expect(response).to redirect_to("/app/session/new")
  end

  # Audit de recette du 17/11 : après « Synchroniser maintenant », rien ne disait que la passe était
  # en cours ni qu'elle était finie avant la passe suivante. L'état le dit : en cours, puis passée ; ou n'a pas abouti.
  it "dit qu'une passe demandée est en cours, puis qu'elle est passée, ou qu'elle n'a pas abouti" do
    sign_in("b.keller")
    post "/app/admin/directory_sync", as: :json
    get "/app/admin/directory_sync", as: :json
    expect(response.parsed_body.slice("pending", "stalled")).to eq("pending" => true, "stalled" => false)
    expect(response.parsed_body["requested_at"]).to be_present
    travel 1.second
    DirectorySyncJob.perform_now(requested_by: User.find_by!(login: "b.keller"), authorized_tenant_ids: [ acme.id ])
    get "/app/admin/directory_sync", as: :json
    expect(response.parsed_body.slice("pending", "stalled")).to eq("pending" => false, "stalled" => false)
    expect(response.parsed_body.dig("last_run", "action")).to eq("directory.synced")
  end

  it "dit qu'une passe demandée il y a plus de 10 minutes et jamais faite n'a pas abouti" do
    sign_in("b.keller")
    post "/app/admin/directory_sync", as: :json
    travel 11.minutes
    get "/app/admin/directory_sync", as: :json
    expect(response.parsed_body.slice("pending", "stalled")).to eq("pending" => false, "stalled" => true)
  end
end
