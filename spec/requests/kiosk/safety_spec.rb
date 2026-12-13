# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12 (consignes de sécurité ou vidéo courte, à chaque visite ou à la première seulement),
# KIO-05 : dues ou non selon le visiteur reconnu (même règle à l'écran et à l'arrivée), vidéo servie par plages d'octets.
RSpec.describe "Kiosque : consignes de sécurité (KIO-12)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:mp4) { "\x00\x00\x00\x18ftypisom\x00\x00\x02\x00isomiso2".b + ("\x00".b * 100) }
  let(:visitor_type) do
    with_tenant(acme) do
      VisitorType.install_defaults!.find { |t| t.key == "delivery" }.tap do |type|
        type.update!(flow: %w[identity host safety summary], safety_frequency: "first",
                     safety_text_i18n: { "fr" => "Gilet jaune obligatoire sur le quai.", "en" => "Yellow vest required on the dock." })
      end
    end
  end
  let(:identity) { { first_name: "Léo", last_name: "Livreur", email: "leo@transports.example" } }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def due(answers = identity) = post("/kiosk/safety", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, answers: answers })
                                .then { response.parsed_body }

  def arrive(viewed)
    # Visite suivante du même visiteur : la précédente est finie (un seul passage ouvert par fiche, 28/11 20h35).
    with_tenant(acme) { CheckIn.present.find_each { |check_in| ArrivalRecorder.depart!(check_in, origin: "desk") } }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: identity, safety_viewed: viewed }
  end

  it "les exige à la première visite et plus ensuite, décision prise à l'arrivée par le serveur seul" do
    # V2 point 15 : le même texte aussi en HTML de notre rendu serveur (texte d'avant converti à la lecture, échappé).
    expect(due).to eq("due" => true, "text" => "Gilet jaune obligatoire sur le quai.",
                      "html" => %(<div class="rt"><p>Gilet jaune obligatoire sur le quai.</p></div>), "video" => nil)
    arrive(false)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to include("safety")
    arrive(true)
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { CheckIn.sole.safety_viewed_at }).to be_present
    arrive(false) # même visiteur (nom + e-mail) : déjà vues, l'arrivée passe sans elles
    expect(response).to have_http_status(:created)
  end

  # Audit neutre du 26/11 : règlement et consignes à leur place dans le parcours, sans 422 ensuite. La
  # tablette demande donc, pour un visiteur sans rendez-vous, ce que l'arrivée exigera, selon la MÊME règle : dispense
  # sur correspondance forte seulement (nom ET e-mail saisis). Révise la G5 du 13/11 (LOW 1) : le refus de l'arrivée
  # révélait déjà cette information. Un homonyme, ou le nom sans l'e-mail, n'est jamais dispensé ; aucun nom renvoyé.
  it "dispense consignes et règlement sur correspondance forte seulement, comme l'arrivée" do
    with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, validity_days: 365) }
    known = identity
    arrive(true)
    with_tenant(acme) do # le visiteur connu a aussi un règlement signé et valable
      visitor = Visitor.match_strong(known.stringify_keys)
      create(:signature, visitor: visitor, policy: Policy.sole, signed_at: 1.hour.ago, expires_at: 1.year.from_now)
      # Le type fait signer le règlement (étape « règlement » au parcours) : la dispense à l'écran a un objet (V2-14).
      visitor_type.update!(flow: %w[identity host policy safety summary])
    end
    ask = ->(path, who) { post(path, params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, identity: who }).then { response.parsed_body } }
    expect(ask.call("/kiosk/safety", known)).to eq("due" => false)
    expect(ask.call("/kiosk/policies", known)["policies"]).to eq([])
    [ known.except(:email), known.merge(email: "autre@exemple.example"), { first_name: "Ana", last_name: "Nonyme", email: "ana@exemple.example" } ].each do |who|
      expect(ask.call("/kiosk/safety", who)["due"]).to be(true)
      expect(ask.call("/kiosk/policies", who)["policies"].size).to eq(1)
    end
    expect(response.body).not_to include("Livreur")
    # Même règle à l'arrivée : le visiteur dispensé à l'écran n'est pas refusé ensuite.
    arrive(false)
    expect(response).to have_http_status(:created)
  end

  # Revue sécurité du 27/11 (MEDIUM 2) : interrogation par nom et e-mail bornée à 20 par minute et par tablette.
  it "limite les demandes de consignes et de règlements à 20 par minute et par tablette", :frozen_clock do
    Rack::Attack.cache.store.clear
    20.times { due }
    expect(response).to have_http_status(:ok)
    due
    expect(response).to have_http_status(:too_many_requests)
  ensure
    Rack::Attack.cache.store.clear
  end

  it "les redemande à chaque visite quand le type le prévoit, dans la langue du visiteur" do
    with_tenant(acme) { visitor_type.update!(safety_frequency: "every") }
    arrive(true)
    post "/kiosk/safety", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, answers: identity, locale: "en" }
    expect(response.parsed_body).to include("due" => true, "text" => "Yellow vest required on the dock.")
  end

  it "saute l'écran sans contenu, ou absent du parcours" do
    with_tenant(acme) { visitor_type.update!(safety_text_i18n: {}) }
    expect(due).to eq("due" => false)
    arrive(false)
    expect(response).to have_http_status(:created)
  end

  it "sert la vidéo du type par plages d'octets, comme l'exige Safari sur iPad" do
    with_tenant(acme) { visitor_type.safety_video.attach(io: StringIO.new(mp4), filename: "consignes.mp4", content_type: "video/mp4") }
    url = due["video"]
    expect(url).to start_with("/kiosk/safety/video?")
    get url, headers: { "Range" => "bytes=0-9" }
    expect(response).to have_http_status(:partial_content)
    expect(response.headers["Content-Range"]).to eq("bytes 0-9/#{mp4.bytesize}")
    expect(response.body.b).to eq(mp4.byteslice(0, 10))
    get url
    expect([ response.status, response.media_type, response.body.bytesize ]).to eq([ 200, "video/mp4", mp4.bytesize ])
    get url, headers: { "Range" => "bytes=9999-" }
    expect(response).to have_http_status(:range_not_satisfiable)
  end

  it "ne déchiffre la vidéo qu'une fois pour plusieurs plages, et jamais l'ancienne après un remplacement (G5 du 13/11, LOW 2)" do
    SafetyVideoCache.clear!
    with_tenant(acme) { visitor_type.safety_video.attach(io: StringIO.new(mp4), filename: "consignes.mp4", content_type: "video/mp4") }
    url = due["video"]
    allow(ActiveStorage::Blob.service).to receive(:download).and_call_original
    3.times { |i| get url, headers: { "Range" => "bytes=#{i * 10}-#{i * 10 + 9}" } }
    expect(ActiveStorage::Blob.service).to have_received(:download).once
    with_tenant(acme) { visitor_type.safety_video.attach(io: StringIO.new(mp4 + "fin".b), filename: "consignes.mp4", content_type: "video/mp4") }
    get due["video"]
    expect(response.body.bytesize).to eq(mp4.bytesize + 3)
  end

  # Revue de code du parcours V2-14, point p14-b : le déjà venu reconnu par le jeton « returning » du lot A (même
  # paramètre `returning`, même vérification : KioskApp::ReturningParam, puis ReturningIdentity) ne revoit pas les consignes déjà vues ;
  # jamais depuis le téléphone (KIO-14).
  describe "jeton « returning » du lot A" do
    let(:fiche) { with_tenant(acme) { Visitor.match_strong(identity.stringify_keys) } }
    let(:returning) do
      Seuil::SealedToken.generate(:qr, { "id" => fiche.public_id, "t" => acme.public_id, "exp" => 15.minutes.from_now.to_i, "o" => "returning" },
                                  purpose: :returning)
    end

    before { arrive(true) } # consignes vues à la première visite

    def due_with(session = self, headers: {}, **params)
      session.post "/kiosk/safety", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id }.merge(params), headers: headers
      session.response.parsed_body["due"]
    end

    def phone_headers
      url = nil
      allow(QrImage).to receive(:data_uri).and_wrap_original { |original, value| (url = value) && original.call(value) }
      post "/kiosk/remote"
      phone = open_session
      phone.get URI(url).request_uri
      [ phone, { "X-Seuil-Remote" => Rack::Utils.parse_query(URI(url).query)["token"] } ]
    end

    it "jeton seul, sans identité tapée : consignes déjà vues, pas redemandées ; sans jeton, dues" do
      expect(due_with).to be(true)
      expect(due_with(returning: returning)).to be(false)
    end

    # Point 2 de la fiche V2, revue m2 : après un refus « autre personne », la tablette garde le jeton et dit new_person ;
    # la fiche montrée ne dispense plus des consignes (sinon impasse : l'arrivée, elle, les exige).
    it "jeton gardé avec new_person : la fiche ne dispense plus, consignes dues" do
      expect(due_with(returning: returning, new_person: true)).to be(true)
    end

    # Vérification du lot A (KioskApp::ReturningParam, qui fait foi) : un jeton qui ne vaut pas ici est REFUSÉ (404,
    # kiosk.qr_rejected journalisé), jamais une dispense.
    it "jeton d'une autre entité ou faux : refusé (404, journalisé), jamais une dispense" do
      foreign = Seuil::SealedToken.generate(:qr, { "id" => fiche.public_id, "t" => create(:tenant, :globex).public_id, "exp" => 15.minutes.from_now.to_i,
                                                   "o" => "returning" }, purpose: :returning)
      [ foreign, "faux" ].each do |token|
        expect(due_with(returning: token)).to be_nil
        expect(response).to have_http_status(:not_found)
      end
      expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").count }).to eq(2)
    end

    it "depuis le téléphone : jamais (consignes dues)" do
      phone, headers = phone_headers
      expect(due_with(phone, headers: headers, returning: returning)).to be(true)
    end
  end
end
