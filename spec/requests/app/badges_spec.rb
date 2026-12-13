# frozen_string_literal: true

require "rails_helper"

# Badge manuel depuis le poste d'accueil (REC-05, REC-06) : rôles, isolation, profil du bâtiment, état « simulé ».
RSpec.describe "Badges au poste d'accueil (REC-05, REC-06)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:check_in) do
    with_tenant(acme) do
      visit = create(:visit, site: site, status: "arrived", scheduled_at: Time.current)
      create(:check_in, visit: visit, site: site)
    end
  end

  before do
    map_groups!(acme)
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, default_access_profile: "batiment").to_h)
  end

  after { SolidQueue::Job.where(class_name: "BadgeSyncJob", finished_at: nil).delete_all }

  it "émet un badge manuel avec le profil du bâtiment, le montre comme simulé, puis le désactive" do
    sign_in("a.martin")
    post "/app/check_ins/#{check_in.public_id}/badge", as: :json
    expect(response).to have_http_status(:accepted)
    expect(response.parsed_body["badge"]).to include("state" => "pending", "profile" => "batiment", "simulated" => true)
    badge = with_tenant(acme) { Badge.last }
    with_tenant(acme) { BadgeLifecycle.sync!(badge) }
    get "/app/presence", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["rows"].first["badge"]).to include("state" => "issued", "simulated" => true, "alert" => false)
    post "/app/check_ins/#{check_in.public_id}/badge", as: :json
    expect(response).to have_http_status(:unprocessable_content)
    delete "/app/check_ins/#{check_in.public_id}/badge", as: :json
    expect(response.parsed_body["badge"]["state"]).to eq("deactivating")
  end

  it "refuse un profil saisi librement : seuls le profil du type ou du bâtiment sont permis (G5 PC2)" do
    sign_in("a.martin")
    post "/app/check_ins/#{check_in.public_id}/badge", params: { access_profile: "Employes-toutes-portes" }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("ni celui du type")
    expect(with_tenant(acme) { Badge.count }).to eq(0)
    post "/app/check_ins/#{check_in.public_id}/badge", params: { access_profile: "batiment" }, as: :json
    expect(response).to have_http_status(:accepted)
  end

  it "refuse l'hôte et la sécurité (403) et le passage d'une autre entité (404)" do
    %w[d.favre c.rossi].each do |login|
      sign_in(login)
      post "/app/check_ins/#{check_in.public_id}/badge", as: :json
      expect(response).to have_http_status(:forbidden)
      delete "/app/session"
    end
    sign_in("a.martin")
    globex_check_in = with_tenant(globex) { create(:check_in) }
    post "/app/check_ins/#{globex_check_in.public_id}/badge", as: :json
    expect(response).to have_http_status(:not_found)
    delete "/app/check_ins/#{globex_check_in.public_id}/badge", as: :json
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { Badge.count } + with_tenant(globex) { Badge.count }).to eq(0)
  end

  it "demande automatiquement le badge d'un intervenant à l'arrivée au poste, sans appeler le contrôle d'accès" do
    contractor = with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "contractor" } }
    sign_in("a.martin")
    post "/app/check_ins", params: { site: site.public_id, visitor_type: contractor.public_id, host: "d.favre", paper_policy: true, tasks_confirmed: true,
                                     answers: { first_name: "Lise", last_name: "Meitner" } }, as: :json
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { Badge.last }).to have_attributes(sync_state: "pending", access_profile: "contractor")
    expect(Seuil::Adapters::AccessControl::Fake::STORE[:calls]).to be_empty
  end
end
