# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : ADM-16 (plusieurs entrées par site, chacune avec ses kiosques et ses notifications) : entrées du
# bâtiment réglées par l'administrateur ; le kiosque appartient à une entrée ; le passage garde son entrée ; l'avis à
# l'hôte cite l'entrée et son lieu d'attente, copie aux destinataires de l'entrée ; registre et liste d'urgence filtrables.
RSpec.describe "Entrées d'un site (ADM-16)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:entrances) do
    [ { key: "principale", name_i18n: { fr: "Entrée principale" } },
      { key: "livraisons", name_i18n: { fr: "Quai des livraisons" }, waiting_area_i18n: { fr: "Guérite du quai" }, notify_emails: [ "quai@acme.example" ] } ]
  end

  before { map_groups!(acme) }

  def set_entrances!
    sign_in("b.keller")
    patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: entrances } }, as: :json
    expect(response).to have_http_status(:ok), response.body
    # Point 18 de la V2 (lot 3, gel paresseux du 07/12) : ce qui est enregistré à l'écran n'atteint la tablette qu'à « Publier ».
    publish!
  end

  def publish! = with_tenant(acme) { KioskPublication.publish!(site.reload.site_tenant_for(acme), author: nil) }

  it "règle les entrées du bâtiment et l'entrée de chaque kiosque, jamais une entrée inconnue" do
    kiosk = create(:kiosk, site: site)
    expect(kiosk.entrance_key).to eq("principale") # entrée par défaut
    set_entrances!
    patch "/app/kiosks/#{kiosk.public_id}", params: { kiosk: { entrance_key: "livraisons" } }, as: :json
    expect(kiosk.reload.entrance_key).to eq("livraisons")
    patch "/app/kiosks/#{kiosk.public_id}", params: { kiosk: { entrance_key: "inventee" } }, as: :json
    expect(kiosk.reload.entrance_key).to eq("principale") # inconnue : l'entrée par défaut
    patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: [ { key: "Bad Key", name_i18n: { fr: "" } } ] } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: [ entrances.first ] } }, as: :json
    expect(site.reload.entrance_list.map { |e| e["key"] }).to eq([ "principale" ])
  end

  it "garde l'entrée d'un kiosque quand l'entrée est renommée (clé stable)" do
    set_entrances!
    kiosk = create(:kiosk, site: site.reload, entrance_key: "livraisons")
    renamed = entrances.deep_dup.tap { |list| list.last[:name_i18n] = { fr: "Quai Nord" } }
    patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: renamed } }, as: :json
    expect([ kiosk.reload.entrance_key, site.reload.entrance_name("livraisons", :fr) ]).to eq([ "livraisons", "Quai Nord" ])
  end

  it "garde l'entrée du passage, cite l'entrée dans l'avis à l'hôte et prévient en copie les destinataires de l'entrée" do
    set_entrances!
    kiosk = create(:kiosk, site: site.reload, entrance_key: "livraisons")
    check_in = with_tenant(acme) do
      visit = create(:visit, site: site, host_user: User.find_by!(login: "b.keller"))
      create(:check_in, visit: visit, site: site, kiosk: kiosk, visitor: create(:visitor, first_name: "Marie", last_name: "Curie"))
    end
    expect(check_in.entrance_key).to eq("livraisons")
    with_tenant(acme) { ArrivalRecorder.after_arrival!(check_in) }
    recipients = with_tenant(acme) { Notification.where(template: "host_mailer.visitor_arrived").map(&:recipient) }
    expect(recipients).to contain_exactly(User.find_by!(login: "b.keller").email, "quai@acme.example")
    mail = with_tenant(acme) { HostMailer.with(check_in: check_in).visitor_arrived.message }
    expect(mail.text_part.decoded).to include("Entrée\u00A0: Quai des livraisons", "Guérite du quai")
    teams = with_tenant(acme) { TeamsText.render("teams.visitor_arrived", { check_in: check_in }, locale: :fr) } # NOT-06, même contenu
    expect(teams).to include("Entrée : Quai des livraisons", "Lieu d'attente : Guérite du quai")
    desk = with_tenant(acme) { create(:check_in, visit: check_in.visit, site: site, visitor: create(:visitor)) }
    expect(desk.entrance_key).to eq("principale") # poste d'accueil : entrée par défaut
  end

  it "sur un site partagé, ne copie jamais l'avis d'un visiteur d'une autre entité aux destinataires de l'entrée" do
    globex = create(:tenant, :globex)
    hall = create(:site, name: "Hall commun", tenants: [ acme, globex ])
    hall.site_tenant_for(acme).update!(primary: true) # Acme gère le bâtiment et ses entrées
    sign_in("b.keller")
    patch "/app/admin/sites/#{hall.public_id}", params: { site: { entrances: entrances } }, as: :json
    expect(response).to have_http_status(:ok), response.body
    kiosk = create(:kiosk, site: hall.reload, entrance_key: "livraisons")
    arrive = lambda do |tenant|
      with_tenant(tenant) do
        visit = create(:visit, site: hall, host_user: create(:user))
        ArrivalRecorder.after_arrival!(create(:check_in, visit: visit, site: hall, kiosk: kiosk, visitor: create(:visitor)))
        Notification.where(template: "host_mailer.visitor_arrived").map(&:recipient)
      end
    end
    expect(arrive.call(globex)).not_to include("quai@acme.example") # visiteur de Globex : pas aux adresses d'Acme
    expect(arrive.call(acme)).to include("quai@acme.example")
  end

  it "filtre la liste d'urgence et le registre par entrée ; une personne sans entrée connue figure sur chaque entrée" do
    set_entrances!
    dock = create(:kiosk, site: site.reload, entrance_key: "livraisons")
    with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: Time.current)
      create(:check_in, visit: visit, site: site, kiosk: dock, visitor: create(:visitor, last_name: "AuQuai"))
      create(:check_in, visit: create(:visit, site: site, scheduled_at: Time.current), site: site, entrance_key: "principale",
                        visitor: create(:visitor, last_name: "AuHall"))
      # Employé pointé (OPT-02) : son entrée n'est pas connue ; jamais oublié d'une liste d'urgence filtrée.
      create(:employee_presence, site: site, user: create(:user, name: "Employé Pointé"))
    end
    get "/app/emergency", params: { site: site.public_id, entrance: "livraisons" }, as: :json
    names = response.parsed_body["rows"].map { |r| r["visitor"] }.join
    expect([ names.include?("AuQuai"), names.include?("AuHall"), names.include?("Employé Pointé") ]).to eq([ true, false, true ])
    expect(response.parsed_body.dig("site", "entrances").map { |e| e["key"] }).to eq(%w[principale livraisons])
    get "/app/emergency", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["rows"].size).to eq(3)
  end

  describe "entrée inconnue (supprimée, clé d'avant les entrées) : jamais oubliée d'une liste d'urgence" do
    def emergency_names(entrance = nil)
      get "/app/emergency", params: { site: site.public_id, entrance: entrance }.compact, as: :json
      response.parsed_body["rows"].map { |r| r["visitor"] }.join(" ")
    end

    it "une personne présente dont l'entrée a été supprimée figure sur chaque liste filtrée, et dans le registre de chaque entrée" do
      set_entrances!
      dock = create(:kiosk, site: site.reload, entrance_key: "livraisons")
      with_tenant(acme) do
        visit = create(:visit, site: site, scheduled_at: Time.current)
        visitor = create(:visitor, last_name: "AuQuai")
        create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived") # participation : ligne du registre
        create(:check_in, visit: visit, site: site, kiosk: dock, visitor: visitor)
      end
      with_tenant(acme) do # « livraisons » retirée, « nord » ajoutée pendant la présence
        site.reload.update!(entrances: [ entrances.first.deep_stringify_keys, { "key" => "nord", "name_i18n" => { "fr" => "Entrée nord" } } ])
      end
      expect([ emergency_names("principale"), emergency_names("nord"), emergency_names ]).to all(include("AuQuai"))
      get "/app/emergency.pdf", params: { site: site.public_id, entrance: "nord" }
      expect(PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join).to include("AuQuai")
      get "/app/registry", params: { site: site.public_id, entrance: "nord" }, as: :json
      expect(response.parsed_body["rows"].map { |r| [ r["visitor"], r["entrance"] ] }).to include([ a_string_including("AuQuai"), nil ])
    end

    it "un passage à clé absente de la liste (migration, donnée ancienne) figure sur chaque liste filtrée" do
      set_entrances!
      with_tenant(acme) do
        create(:check_in, visit: create(:visit, site: site, scheduled_at: Time.current), site: site, entrance_key: "hall-1990",
                          visitor: create(:visitor, last_name: "Ancien"))
      end
      expect([ emergency_names("principale"), emergency_names("livraisons") ]).to all(include("Ancien"))
    end

    it "ne réutilise jamais la clé d'une entrée retirée : l'ancien passage reste inconnu, donc sur toutes les listes" do
      set_entrances!
      with_tenant(acme) do
        create(:check_in, visit: create(:visit, site: site, scheduled_at: Time.current), site: site, entrance_key: "livraisons",
                          visitor: create(:visitor, last_name: "Retire"))
      end
      patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: [ entrances.first ] } }, as: :json
      expect(response).to have_http_status(:ok)
      patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: entrances } }, as: :json # « livraisons » de nouveau
      expect(response).to have_http_status(:unprocessable_content)
      renamed = [ entrances.first, entrances.last.merge(key: "livraisons-2") ]
      patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: renamed } }, as: :json
      expect(response).to have_http_status(:ok)
      expect([ emergency_names("principale"), emergency_names("livraisons-2") ]).to all(include("Retire"))
    end
  end

  it "ne montre les adresses en copie des entrées qu'à l'entité qui gère le bâtiment" do
    globex = create(:tenant, :globex)
    hall = create(:site, name: "Hall commun", tenants: [ acme, globex ])
    hall.site_tenant_for(acme).update!(primary: true)
    sign_in("b.keller")
    patch "/app/admin/sites/#{hall.public_id}", params: { site: { entrances: entrances } }, as: :json
    expect(response.parsed_body.dig("site", "entrances").last["notify_emails"]).to eq([ "quai@acme.example" ])
    delete "/app/session"
    map_groups!(globex)
    sign_in("f.dubois", slug: "globex")
    get "/app/admin/sites/#{hall.public_id}", as: :json
    expect(response).to have_http_status(:ok)
    listed = response.parsed_body.dig("site", "entrances")
    expect(listed.map { |e| e["key"] }).to eq(%w[principale livraisons])
    expect(listed).to all(satisfy { |e| !e.key?("notify_emails") })
    expect(response.body).not_to include("quai@acme.example")
  end

  # Audit de recette du 17/11 (ROUGE ADM-16) : le récapitulatif du kiosque disait le lieu d'attente du SITE alors que
  # l'e-mail à l'hôte disait celui de l'entrée de la borne. Une seule règle : CheckIn#waiting_area.
  it "annonce au visiteur, à l'hôte et dans Teams le même lieu d'attente : celui de l'entrée, sinon celui du site" do
    set_entrances!
    site.reload.site_tenant_for(acme).update_settings!(texts: { "waiting_area" => { "fr" => "Salon d'accueil" } })
    # Assemblage V2 (E6) : la tablette ne connaît que les types de la version PUBLIÉE ; le type existe avant « Publier ».
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    publish!
    { "livraisons" => "Guérite du quai", "principale" => "Salon d'accueil" }.each do |entrance, place|
      kiosk = create(:kiosk, site: site, entrance_key: entrance)
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
      post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: type.public_id, host: TenantDirectory.host_token("b.keller", acme),
                                         answers: { first_name: "Marie", last_name: "Curie #{entrance}" } }, headers: { "Accept-Language" => "fr" }
      expect(response).to have_http_status(:created), response.body
      expect(response.parsed_body["waiting_area"]).to eq(place)
      check_in = with_tenant(acme) { CheckIn.find_by!(public_id: response.parsed_body.dig("check_in", "public_id")) }
      mail = with_tenant(acme) { HostMailer.with(check_in: check_in).visitor_arrived.message }
      expect(mail.text_part.decoded).to include(place)
      teams = with_tenant(acme) { TeamsText.render("teams.visitor_arrived", { check_in: check_in }, locale: :fr) }
      expect(teams).to include(place)
    end
  end
end
