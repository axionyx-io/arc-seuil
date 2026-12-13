# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Liste d'urgence imprimable et en mode dégradé (URG-05, DISP-02, DISP-03, critère v1.0) ; tests négatifs §4.5.
RSpec.describe "Liste d'urgence en PDF et mode dégradé (URG-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) do
    create(:site, name: "Hall commun", tenants: [ acme, globex ], assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } } ])
  end

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ")

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "Marie", last_name: "Curie")) }
    with_tenant(globex) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "Max", last_name: "Planck")) }
  end

  it "imprime la liste du site entier pendant un exercice, avec le bandeau EXERCICE, l'heure et les états" do
    evacuation, = CrossTenant::Emergency.start!(hall, AuthContext.new(create(:user), globex), drill: true)
    sign_in("c.rossi")
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect(response.media_type).to eq("application/pdf")
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["X-Seuil-Generated-At"]).to be_present
    expect(pdf_text).to include("EXERCICE", "Liste d'urgence", "Marie Curie", "Max Planck", "Non retrouvé")
    export = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "export.created" }
    expect(export.after_data).to include("type" => "emergency", "rows" => 2)
    expect(export.after).not_to include("Curie")
    CrossTenant::Emergency.end!(evacuation, AuthContext.new(create(:user), globex))
  end

  it "reste servie (JSON et PDF) quand le contrôle d'accès, la messagerie et le Wi-Fi sont en panne (DISP-02, critère v1.0)" do
    sign_in("a.martin") # connexion d'abord (l'annuaire n'est pas en cause ici), puis tout adaptateur en panne
    allow(Seuil::Adapters).to receive(:for).and_raise(Seuil::Adapters::AccessControl::Base::Unavailable, "tout est coupé")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "Marie Curie" ])
    get "/app/emergency.pdf", params: { site: hall.public_id, offline: 1 }
    expect([ response.status, response.media_type ]).to eq([ 200, "application/pdf" ])
    expect(Seuil::Adapters).not_to have_received(:for)
  end

  it "est réservée à evacuation.manage ou export.emergency : l'hôte reçoit 403 (§4.5)" do
    sign_in("d.favre")
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect(response).to have_http_status(:forbidden)
  end

  # Marqueur de session de la copie hors ligne (GO d'Axionyx du 28/11 12h1x) : plus aucune clé posée par le
  # serveur ; la clé est générée par la page, non extractible, en IndexedDB.
  def offline_cookie = Array(response.headers["Set-Cookie"]).join("\n").split("\n").find { |c| c.start_with?("seuil_offline_id=") }

  it "ne pose le marqueur de la copie hors ligne que pour une session autorisée, lié à la session et à l'entité (G5 PC3)" do
    sign_in("a.martin")
    get "/app"
    cookie = offline_cookie
    expect(cookie).to match(/\Aseuil_offline_id=[0-9a-f]{64};/)
    expect(cookie.downcase).to include("path=/app", "samesite=strict", "expires=")
    expect(cookie).not_to include("httponly")
    key = cookie[/=([0-9a-f]{64})/, 1]
    get "/app"
    expect(offline_cookie[/=([0-9a-f]{64})/, 1]).to eq(key) # stable pour la même session et la même entité
    delete "/app/session"
    expect(offline_cookie).to match(/\Aseuil_offline_id=;.*max-age=0/i) # retirée à la déconnexion
    sign_in("a.martin")
    get "/app"
    expect(offline_cookie[/=([0-9a-f]{64})/, 1]).to be_present.and(satisfy { |k| k != key }) # autre session, autre clé
  end

  it "retire le marqueur pour un rôle sans droit au PDF, à l'expiration de la session et sur la page de connexion" do
    sign_in("d.favre")
    cookies["seuil_offline_id"] = "a" * 64 # laissée par une session précédente sur ce poste
    get "/app"
    expect(offline_cookie).to match(/\Aseuil_offline_id=;/)
    delete "/app/session"
    sign_in("a.martin")
    get "/app"
    expect(offline_cookie).to match(/=[0-9a-f]{64};/)
    Session.update_all(expires_at: 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations
    get "/app"
    expect(response).to redirect_to("/app/session/new")
    expect(offline_cookie).to match(/\Aseuil_offline_id=;/)
    cookies["seuil_offline_id"] = "a" * 64
    get "/app/session/new"
    expect(offline_cookie).to match(/\Aseuil_offline_id=;/)
    expect(response.body).to include("/app-emergency-purge.js")
  end

  it "encode le nom du site dans l'en-tête sans jamais couper une séquence %XX" do
    hall.update!(name: "Hall — #{'é' * 100}")
    sign_in("c.rossi")
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect(CGI.unescape(response.headers["X-Seuil-Site"])).to eq(hall.name.first(80))
  end

  it "borne la vie de la copie : 8 h au plus, fin de journée du site au plus tard" do
    sign_in("c.rossi")
    travel_to(Time.zone.parse("2026-10-23 09:00")) do
      get "/app/emergency.pdf", params: { site: hall.public_id, offline: 1 }
      expect(Time.zone.parse(response.headers["X-Seuil-Offline-Expires-At"])).to eq(Time.zone.parse("2026-10-23 17:00"))
    end
    travel_to(Time.zone.parse("2026-10-23 20:00")) do
      get "/app/emergency.pdf", params: { site: hall.public_id, offline: 1 }
      expires = Time.zone.parse(response.headers["X-Seuil-Offline-Expires-At"])
      expect(expires).to eq(Time.zone.parse("2026-10-23 20:00").in_time_zone(hall.zone).end_of_day.change(usec: 999_000))
      # Génération et échéance en millisecondes : la page en tire la durée de vie sans marge de troncature.
      expect(response.headers["X-Seuil-Generated-At"]).to match(/T\d{2}:\d{2}:\d{2}\.\d{3}/)
    end
  end

  it "sert un service worker de portée /app qui ne garde que la page de repli et efface les copies sur « clear »" do
    get "/app/service-worker.js"
    expect(response.headers["Service-Worker-Allowed"]).to eq("/app")
    expect(response.body).to include("seuil-app-offline-v4", "\"clear\"", "url.pathname.startsWith(\"/app/\")")
    expect(response.body).not_to include("/app/emergency.pdf", "cache.put", 'SHELL = "seuil-app-offline-v3"') # v3 remplacée
    sign_in("a.martin")
    delete "/app/session"
    expect(response.headers["Clear-Site-Data"]).to be_nil # jamais « storage » : le kiosque de la même origine garde son cache
  end

  # G5 Axionyx du 14/11 11h04 : le bouton SMS d'évacuation se décide sur le réglage seul ; adaptateurs en
  # panne et SMS réglé : page servie, bouton proposé, aucun adaptateur construit ; « none » : pas de bouton.
  it "propose le SMS d'évacuation d'après le réglage seul, sans construire d'adaptateur, même tout en panne (DISP-02)" do
    sign_in("a.martin")
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("gateway")
    allow(Seuil::Adapters).to receive(:for).and_raise(Seuil::Adapters::AccessControl::Base::Unavailable, "tout est coupé")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect([ response.status, response.parsed_body["sms_available"] ]).to eq([ 200, true ])
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("none")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["sms_available"]).to be(false)
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("fake")
    expect(Seuil::Adapters.configured?(:sms, tenant: acme)).to be(false) # factice en production : jamais proposé
    expect(Seuil::Adapters).not_to have_received(:for)
  end

  # G5 Axionyx de de424dbe (MEDIUM) : sans libicu (installation hors image), la liste d'urgence reste servie avec le nom.
  it "sert la liste d'urgence avec le nom arabe en lettres isolées quand ICU est absente" do
    allow(BidiText::Icu).to receive(:load!).and_raise(LoadError, "libicuuc introuvable (paquet libicu72)")
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "فاطمة", last_name: "الزهراء")) }
    sign_in("c.rossi")
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect([ response.status, response.media_type ]).to eq([ 200, "application/pdf" ])
    expect(pdf_text).to include("فاطمة الزهراء", "Marie Curie")
  end

  # Revue review_rec10_audit (MEDIUM) : la liste d'urgence imprime TOUT nom tel quel (sécurité des personnes), en
  # grec, cyrillique, chinois et vietnamien, en direct comme dans la copie hors ligne ; aucun « ? ». L'arabe et l'hébreu
  # s'impriment liés et de droite à gauche (décision d'Axionyx du 16/11 19h02 ; spec/services/roster_pdf_rtl_spec.rb).
  it "imprime les noms en grec, cyrillique, arabe, hébreu, chinois et vietnamien, en direct et hors ligne" do
    names = [ %w[Ελένη Παπαδοπούλου], %w[Анна Иванова], %w[小明 王], [ "Thị Hương", "Nguyễn" ] ]
    rtl = { %w[فاطمة الزهراء] => "\u0621\uFE8D\uFEAE\uFEEB\uFEB0\uFEDF\uFE8D \uFE94\uFEE4\uFEC3\uFE8E\uFED3", %w[שרה לוי] => "יול הרש" }
    with_tenant(acme) do
      (names + rtl.keys).each { |first, last| create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: first, last_name: last)) }
    end
    sign_in("c.rossi")
    [ {}, { offline: 1 } ].each do |extra|
      get "/app/emergency.pdf", params: { site: hall.public_id, **extra }
      text = pdf_text.gsub(/\s+/, " ")
      expect(text).to include(*names.map { |first, last| "#{first} #{last}" }, *rtl.values)
      expect(text).not_to include("?")
      expect(response.body.bytesize).to be < 600.kilobytes # polices sous-ensembles : la copie hors ligne reste légère
    end
  end
end
