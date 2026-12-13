# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-02, RGPD-04, VIS-10, KIO-04. Lot du 11/12 (alerte revue de code 14h46, Axionyx 14h49) : un nom grec,
# cyrillique, chinois ou arabe donnait un nom normalisé VIDE ; la recherche RGPD rendait d'autres personnes, la liste
# de surveillance ne détectait jamais un interdit à nom non latin et le kiosque reprenait la fiche d'un autre nom non
# latin. Chaque écriture se retrouve, et seulement elle.
RSpec.describe "Noms non latins (SEC-02, RGPD-04, VIS-10, KIO-04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first.tap { |t| t.update!(access_profile: "visiteur") } } }
  let(:names) do
    { "grec" => %w[Ελένη Παπαδοπούλου], "cyrillique" => %w[Мария Иванова], "chinois" => %w[小明 王], "arabe" => %w[ليلى حداد] }
  end

  before do
    map_groups!(acme)
    hall.site_tenant_for(acme).update_settings!(access_control: true)
  end

  def arrive(first, last, company = "")
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: first, last_name: last, company: company } }
    expect(response).to have_http_status(:success)
  end

  it "détecte à l'arrivée un interdit à nom grec, cyrillique, chinois ou arabe, et seulement lui" do
    with_tenant(acme) { names.each_value { |first, last| create(:watchlist_entry, first_name: first, last_name: last, kind: "banned") } }
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    arrive("Δημήτρης", "Γεωργίου") # autre nom grec, absent de la liste
    expect(with_tenant(acme) { WatchlistAlert.count }).to eq(0)
    names.each_value { |first, last| arrive(first, last) }
    alerts = with_tenant(acme) { WatchlistAlert.order(:id).map { |a| [ a.match_kind, a.watchlist_entry.last_name ] } }
    expect(alerts).to eq(names.values.map { |_, last| [ "strict", last ] })
  end

  it "au kiosque, sans e-mail ni entreprise, un nom non latin ne reprend jamais la fiche d'un AUTRE nom non latin" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    arrive("Ελένη", "Παπαδοπούλου")
    arrive("Мария", "Иванова")
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Ελένη", last_name: "ΠΑΠΑΔΟΠΟΎΛΟΥ", company: "" } }
    expect(response).to have_http_status(:conflict) # même personne, autre casse : sa fiche, déjà sur place
    visitors = with_tenant(acme) { Visitor.order(:id).map(&:last_name) }
    expect(visitors).to eq(%w[Παπαδοπούλου Иванова])
  end

  it "retrouve la personne pour une demande RGPD (recherche puis export), et elle seule" do
    people = with_tenant(acme) do
      names.transform_values { |first, last| create(:visitor, first_name: first, last_name: last) }.tap do
        create_list(:visitor, 3) # noms latins sans rapport
      end
    end
    sign_in("b.keller")
    names.each do |script, (first, last)|
      get "/app/admin/data_subjects", params: { q: "#{first} #{last}" }, as: :json
      expect(response.parsed_body["subjects"].pluck("public_id")).to eq([ people[script].public_id ]), script
      get "/app/admin/data_subjects/#{people[script].public_id}/export"
      expect(response.parsed_body["identity"]).to include("last_name" => last)
    end
    get "/app/admin/data_subjects", params: { q: "★★★" }, as: :json # sans lettre ni chiffre : personne, jamais tout le monde
    expect(response.parsed_body["subjects"]).to eq([])
  end

  it "cherche au carnet par nom entier et par début de mot non latin" do
    with_tenant(acme) do
      create(:visitor, first_name: "Ελένη", last_name: "Παπαδοπούλου", owner_user: nil)
      create(:visitor, first_name: "Мария", last_name: "Иванова", owner_user: nil)
    end
    sign_in("a.martin")
    found = lambda do |q|
      get "/app/visitors", params: { q: q }
      response.parsed_body["visitors"].map { |v| v["last_name"] }
    end
    expect([ found.call("παπαδοπουλου"), found.call("Ελένη Παπαδοπούλου"), found.call("Παπ") ]).to all(eq([ "Παπαδοπούλου" ]))
    expect(found.call("Иван")).to eq([ "Иванова" ])
    expect(found.call("★★★")).to eq([])
  end
end
