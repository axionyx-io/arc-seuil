# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-01, URG-02. Démo du 12/11/2026 : l'écran « Urgence » ouvrait le premier site par ordre
# alphabétique, où personne n'était présent. Sans site demandé, il ouvre le site où une évacuation est en cours, sinon
# le site par défaut de l'entité (comme le registre et « Sur site »), sinon le premier.
RSpec.describe "Urgence : site ouvert par défaut (URG-01, URG-02)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:siege) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:zone) { create(:site, name: "Acme — zone sud", tenants: [ acme ]) }

  before do
    create(:site, name: "Acme — atelier", tenants: [ acme ]) # premier par ordre alphabétique, jamais le site par défaut
    map_groups!(acme)
    with_tenant(acme) { siege.site_tenant_for(acme).update_settings!(default_site: true) }
    sign_in("a.martin")
  end

  def opened_site
    get "/app/emergency", as: :json
    expect(response).to have_http_status(:ok)
    response.parsed_body.dig("site", "name")
  end

  it "ouvre le site par défaut de l'entité, pas le premier par ordre alphabétique" do
    expect(opened_site).to eq("Acme — siège")
  end

  it "ouvre d'abord le site où une évacuation est en cours, puis revient au site par défaut une fois terminée" do
    evacuation, = CrossTenant::Emergency.start!(zone, AuthContext.new(User.find_by!(login: "a.martin"), acme), drill: true)
    expect(opened_site).to eq("Acme — zone sud")
    CrossTenant::Emergency.end!(evacuation, AuthContext.new(User.find_by!(login: "a.martin"), acme))
    expect(opened_site).to eq("Acme — siège")
  end

  it "ouvre le premier site quand l'entité n'a pas de site par défaut, et le site demandé quand il y en a un" do
    with_tenant(acme) { siege.site_tenant_for(acme).update_settings!(default_site: false) }
    expect(opened_site).to eq("Acme — atelier")
    get "/app/emergency", params: { site: zone.public_id }, as: :json
    expect(response.parsed_body.dig("site", "name")).to eq("Acme — zone sud")
  end
end
