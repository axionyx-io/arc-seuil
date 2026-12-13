# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-14 (enregistrement sans contact : QR affiché sur le kiosque, parcours terminé sur le
# smartphone du visiteur) : QR à usage unique et à durée courte, propre au kiosque ; le premier téléphone qui l'ouvre le
# lie ; seules les actions du parcours d'arrivée ; l'arrivée est enregistrée au nom du kiosque et consomme la session.
RSpec.describe "Kiosque : enregistrement sans contact (KIO-14)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:phone) { open_session }
  let(:answers) { { first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example" } }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  # QR de la tablette : l'adresse encodée (décodée ici sans lire la base, qui n'a que l'empreinte du jeton).
  def issue_qr!
    url = nil
    allow(QrImage).to receive(:data_uri).and_wrap_original { |original, value| (url = value) && original.call(value) }
    post "/kiosk/remote"
    expect(response).to have_http_status(:ok)
    URI(url).request_uri # /visit/kiosk?token=… : jeton hors du chemin (filtré des journaux, revue sécurité 8495119)
  end

  def remote_headers(path) = { "X-Seuil-Remote" => Rack::Utils.parse_query(URI(path).query)["token"] }

  def arrive_from(session, path)
    session.post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                               host: TenantDirectory.host_token("d.favre", acme), answers: answers },
                                     headers: remote_headers(path)
    session.response
  end

  it "ouvre le parcours sur le téléphone et enregistre l'arrivée au nom du kiosque, une seule fois" do
    path = issue_qr!
    expect(path).to start_with("/visit/kiosk?token=")
    phone.get path
    expect([ phone.response.status, phone.response.headers["Referrer-Policy"], phone.response.body.include?("Hall commun") ]).to eq([ 200, "no-referrer", true ])
    phone.get "/kiosk/state", headers: remote_headers(path).merge("Accept" => "application/json")
    expect(phone.response).to have_http_status(:ok)
    expect(arrive_from(phone, path)).to have_http_status(:created)
    expect(with_tenant(acme) { CheckIn.sole }).to have_attributes(kiosk: kiosk, origin: "kiosk")
    expect(arrive_from(phone, path)).to have_http_status(:gone) # usage unique
    phone.get path
    expect(phone.response).to have_http_status(:gone)
    expect(with_tenant(acme) { CheckIn.count }).to eq(1)
  end

  # Audit neutre du 26/11 (sécurité visible) : la page retire le jeton de la barre d'adresse ; un rechargement de
  # /visit/kiosk sans jeton reprend le parcours sur CE téléphone (cookie chiffré, HttpOnly), jamais sur un autre.
  it "reprend le parcours après un rechargement sans jeton dans l'adresse, sur le même téléphone seulement" do
    path = issue_qr!
    phone.get path
    phone.get "/visit/kiosk"
    expect([ phone.response.status, phone.response.body.include?("Hall commun") ]).to eq([ 200, true ])
    other = open_session
    other.get "/visit/kiosk"
    expect(other.response).to have_http_status(:gone)
  end

  it "refuse un autre téléphone qui scanne le même QR, un QR expiré, un jeton inconnu" do
    path = issue_qr!
    phone.get path
    other = open_session
    other.get path
    expect(other.response).to have_http_status(:gone) # page du lien : 410 quelle que soit la raison (SECU-10)
    expect(arrive_from(other, path)).to have_http_status(:not_found)
    expired = issue_qr!
    travel(KioskRemoteSession::TTL + 1.second) do
      open_session.tap { |late| late.get expired }.then { |late| expect(late.response).to have_http_status(:gone) }
    end
    open_session.tap { |s| s.get "/visit/kiosk?token=inconnu" }.then { |s| expect(s.response).to have_http_status(:gone) }
    reasons = CrossTenant::AuditTrail.events_for(nil).select { |e| e.action == "kiosk.remote_rejected" }.map { |e| e.after_data["reason"] }
    expect(reasons).to include("other_phone", "expired") # sessions existantes
    expect(reasons).not_to include("invalid") # jeton inconnu : journal Rails seulement (revue sécurité 8495119, MEDIUM-2)
  end

  it "n'ouvre au téléphone que le parcours d'arrivée : ni départ, ni nouveau QR, ni battement de la tablette" do
    path = issue_qr!
    phone.get path
    phone.post "/kiosk/departures", params: { token: "x" }, headers: remote_headers(path)
    expect(phone.response).to have_http_status(:not_found)
    phone.post "/kiosk/remote", headers: remote_headers(path)
    expect(phone.response).to have_http_status(:not_found)
    phone.post "/kiosk/heartbeat", headers: remote_headers(path)
    expect(phone.response).to have_http_status(:not_found)
    phone.post "/kiosk/departures/by_email", params: { tenant: acme.public_id, email: "x@exemple.ch" }, headers: remote_headers(path) # V2-3
    expect(phone.response).to have_http_status(:not_found)
  end

  it "rend la session si l'arrivée est refusée (formulaire incomplet), puis l'accepte complétée" do
    path = issue_qr!
    phone.get path
    phone.post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, answers: { first_name: "Marie" } },
                                   headers: remote_headers(path)
    expect(phone.response).to have_http_status(:unprocessable_content)
    expect(arrive_from(phone, path)).to have_http_status(:created)
  end

  it "ne laisse au plus que 3 QR vivants par tablette, et jamais un QR créé par un aperçu" do
    paths = Array.new(4) { issue_qr! }
    live = KioskRemoteSession.where(kiosk: kiosk).live.count
    expect(live).to eq(3)
    first = open_session.tap { |s| s.get paths.first }
    expect(first.response).to have_http_status(:gone)
  end

  # Revue sécurité 8495119 (MEDIUM) : la limite des recherches suit la SESSION du téléphone, pas son adresse.
  it "refuse la 31e recherche d'une même session depuis deux adresses, sans gêner une autre session", :frozen_clock do
    Rack::Attack.cache.store.clear
    path = issue_qr!
    phone.get path
    headers = remote_headers(path).merge("Accept" => "application/json")
    30.times { |i| phone.post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }, headers: headers, env: { "REMOTE_ADDR" => "203.0.113.#{(i % 2) + 1}" } }
    expect(phone.response).not_to have_http_status(:too_many_requests)
    phone.post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }, headers: headers, env: { "REMOTE_ADDR" => "198.51.100.9" }
    expect(phone.response).to have_http_status(:too_many_requests)
    # Contre-épreuve : une autre session (autre téléphone, autre QR) n'est pas comptée avec la première.
    other = open_session
    other_path = issue_qr!
    other.get other_path
    other.post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }, headers: remote_headers(other_path).merge("Accept" => "application/json"),
                              env: { "REMOTE_ADDR" => "203.0.113.1" }
    expect(other.response).not_to have_http_status(:too_many_requests)
  ensure
    Rack::Attack.cache.store.clear
  end

  # Décision d'Axionyx du 14/11 12h26 (revue 8495119, LOW) : au téléphone, recherche seule, 5 résultats au plus, nom et
  # entité (jamais service, e-mail ni photo) ; la tablette garde 10 résultats avec le service.
  it "ne montre au téléphone que 5 hôtes au plus, nom et entité seulement ; la tablette garde le service" do
    limits = []
    allow_any_instance_of(TenantDirectory).to receive(:search).and_wrap_original do |original, query, **options| # rubocop:disable RSpec/AnyInstance
      limits << options[:limit]
      original.call(query, **options)
    end
    path = issue_qr!
    phone.get path
    phone.post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }, headers: remote_headers(path).merge("Accept" => "application/json")
    hosts = phone.response.parsed_body["hosts"]
    expect(hosts).not_to be_empty
    expect(hosts.map(&:keys).uniq).to eq([ %w[id name tenant] ])
    expect(hosts.first["tenant"]).to eq(acme.name)
    phone.post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fa" }, headers: remote_headers(path).merge("Accept" => "application/json")
    expect(phone.response).to have_http_status(:unprocessable_content) # 3 lettres au moins
    # Contre-épreuve : la tablette (cookie d'appareil) garde 10 résultats, nom et service.
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    expect(response.parsed_body["hosts"].map(&:keys).uniq).to eq([ %w[id name department] ])
    expect(limits).to eq([ 5, 10 ])
  end

  # Revue sécurité 8495119 (MEDIUM-2, Axionyx 12h26) : jeton inventé à chaque requête → borne par ADRESSE, et rien au
  # journal d'audit (sa chaîne et son verrou servent aussi l'évacuation).
  it "borne les jetons inventés par adresse (429 au-delà de 120 par minute) sans écrire une ligne d'audit", :frozen_clock do
    Rack::Attack.cache.store.clear
    before = ActsAsTenant.without_tenant { AuditEvent.where(action: "kiosk.remote_rejected").count }
    statuses = Array.new(121) do |i|
      phone.get "/kiosk/state", headers: { "X-Seuil-Remote" => "invente-#{i}", "Accept" => "application/json" }, env: { "REMOTE_ADDR" => "203.0.113.7" }
      phone.response.status
    end
    expect(statuses.first(120).uniq).not_to include(429)
    expect(statuses.last).to eq(429)
    expect(ActsAsTenant.without_tenant { AuditEvent.where(action: "kiosk.remote_rejected").count }).to eq(before)
    # Contre-épreuve : une autre adresse n'est pas bloquée par la première.
    other = open_session
    other.get "/kiosk/state", headers: { "X-Seuil-Remote" => "invente-x", "Accept" => "application/json" }, env: { "REMOTE_ADDR" => "198.51.100.20" }
    expect(other.response).not_to have_http_status(:too_many_requests)
  ensure
    Rack::Attack.cache.store.clear
  end

  it "journalise le refus d'une session existante une fois par minute au plus", :frozen_clock do
    path = issue_qr!
    phone.get path
    count = -> { ActsAsTenant.without_tenant { AuditEvent.where(action: "kiosk.remote_rejected").count } }
    before = count.call
    3.times { phone.post "/kiosk/departures", params: { token: "x" }, headers: remote_headers(path) } # action interdite au téléphone
    expect(phone.response).to have_http_status(:not_found)
    expect(count.call).to eq(before + 1)
    travel 61.seconds # horloge déjà figée par :frozen_clock
    phone.post "/kiosk/departures", params: { token: "x" }, headers: remote_headers(path)
    expect(count.call).to eq(before + 2)
  end

  # Revue CDC cdc_tete_96c6040 (LOW-1 de cdc_8be527b_kio14) : une action qui LÈVE ne consomme pas la session du téléphone.
  it "rend la session si l'arrivée lève une erreur, puis l'accepte" do
    path = issue_qr!
    phone.get path
    allow(ArrivalRecorder).to receive(:walk_in!).and_raise(ActiveRecord::Deadlocked, "verrou")
    expect { arrive_from(phone, path) }.to raise_error(ActiveRecord::Deadlocked)
    expect(KioskRemoteSession.last.used_at).to be_nil
    allow(ArrivalRecorder).to receive(:walk_in!).and_call_original
    expect(arrive_from(phone, path)).to have_http_status(:created)
  end
end
