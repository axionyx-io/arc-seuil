# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-13 (questionnaire de pré-visite et dépôt de documents, assurance, certificat, ≤ 5 Mo par
# fichier) : du lien de l'invitation au stockage chiffré, à la réception (téléchargement journalisé), au kiosque (réponses
# reprises) et à l'effacement (purge, RGPD-04).
RSpec.describe "Questionnaire de pré-visite et documents (VIS-13)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:visitor_type) do
    with_tenant(acme) do
      VisitorType.install_defaults!.find { |t| t.key == "contractor" }.tap do |type|
        create(:form_field, visitor_type: type, key: "vehicule", kind: "text", requirement: "required", label_i18n: { "fr" => "Plaque du véhicule" })
        type.reload.update!(questionnaire: true, document_requests: [
          { "key" => "assurance", "label_i18n" => { "fr" => "Attestation d'assurance" }, "required" => true },
          { "key" => "certificat", "label_i18n" => { "fr" => "Certificat d'habilitation" }, "required" => false }
        ])
      end
    end
  end
  let(:participation) do
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 2.days.from_now, host_user: User.find_by(login: "d.favre") || create(:user, login: "d.favre", name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Léa", last_name: "Monteuse", email: "lea@elec.example"))
    end
  end
  let(:pdf) { "%PDF-1.4\n% attestation fictive\n".b + ("x".b * 200) }

  before { map_groups!(acme) }

  def issue(purpose = "questionnaire", uses: 5)
    with_tenant(acme) { VisitLink.issue!(visit: participation.visit, visitor: participation.visitor, purpose: purpose, uses: uses) }.last
  end

  def file(bytes, name = "attestation.pdf", type = "application/pdf") = Rack::Test::UploadedFile.new(StringIO.new(bytes), type, true, original_filename: name)

  def submit(token, answers: { vehicule: "VD 123 456" }, documents: { assurance: file(pdf) })
    post "/visit/#{token}/questionnaire", params: { answers: answers, documents: documents }
  end

  it "présente les champs et les documents demandés, puis garde les réponses et le document chiffrés, journalisés" do
    token = issue
    get "/visit/#{token}"
    context = JSON.parse(Nokogiri::HTML5(response.body).at_css("#visit")["data-context"])
    expect(context.dig("questionnaire", "fields").map { |f| f["label"] }).to eq([ "Plaque du véhicule" ])
    expect(context.dig("questionnaire", "documents").map { |d| [ d["label"], d["required"] ] })
      .to eq([ [ "Attestation d'assurance", true ], [ "Certificat d'habilitation", false ] ])

    submit(token)
    expect(response).to have_http_status(:created), response.body
    with_tenant(acme) do
      vv = participation.reload
      expect(vv.questionnaire_answers).to eq("vehicule" => "VD 123 456")
      expect(VisitVisitor.connection.select_value("SELECT questionnaire_data FROM visit_visitors WHERE id = #{vv.id}")).not_to include("VD 123")
      document = vv.documents.sole
      expect([ document.request_key, document.file.content_type, document.file.filename.to_s ]).to eq([ "assurance", "application/pdf", "assurance.pdf" ])
      expect(File.binread(ActiveStorage::Blob.service.path_for(document.file.blob.key))).not_to start_with("%PDF") # chiffré
      expect(AuditEvent.find_by!(action: "questionnaire.submitted").after_data).to eq("answers" => 1, "documents" => [ "assurance" ])
    end
  end

  it "refuse un document obligatoire absent, un faux PDF, un fichier de plus de 5 Mo, un champ obligatoire vide, sans rien garder" do
    token = issue
    submit(token, documents: {})
    expect(response.parsed_body["fields"]).to include("document_assurance")
    submit(token, documents: { assurance: file("<script>alert(1)</script>", "piege.pdf") })
    expect(response.parsed_body["fields"]).to include("document_assurance")
    stub_const("VisitorDocument::MAX_BYTES", 100)
    submit(token)
    expect(response.parsed_body["fields"]["document_assurance"]).to include("Mo")
    stub_const("VisitorDocument::MAX_BYTES", 5.megabytes)
    submit(token, answers: { vehicule: "" })
    expect(response.parsed_body["fields"]).to include("vehicule")
    expect(with_tenant(acme) { [ VisitorDocument.count, participation.reload.questionnaire_at ] }).to eq([ 0, nil ])
    expect(with_tenant(acme) { VisitLink.last.uses_left }).to eq(5) # un envoi refusé ne consomme pas le lien
  end

  it "remplace un document redéposé, garde l'ancien s'il n'est pas renvoyé, et refuse un lien d'une autre finalité ou épuisé" do
    token = issue(uses: 2)
    submit(token)
    submit(token, documents: { certificat: file(pdf, "habilitation.pdf") })
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { participation.documents.pluck(:request_key).sort }).to eq(%w[assurance certificat])
    submit(token)
    expect(response).to have_http_status(:gone)
    post "/visit/#{issue('sign')}/questionnaire", params: { answers: { vehicule: "X" } }
    expect(response).to have_http_status(:not_found)
  end

  # LOW de la revue de code de VIS-13 et RGPD-04 : un lien de questionnaire expiré ne montre plus la page et refuse l'envoi, sans rien
  # garder (l'expiration n'était testée que sur VisitLink en général).
  it "refuse un lien de questionnaire expiré, à l'affichage comme à l'envoi, sans rien garder" do
    token = issue
    travel VisitLink::DEFAULT_TTL + 1.minute do
      get "/visit/#{token}"
      expect(response).to have_http_status(:gone)
      expect(response.body).not_to include("Plaque du véhicule", "Attestation d'assurance")
      submit(token)
      expect(response).to have_http_status(:gone)
    end
    expect(with_tenant(acme) { [ participation.reload.questionnaire_at, participation.documents.count ] }).to eq([ nil, 0 ])
  end

  it "montre réponses et documents à la réception et à l'hôte de la visite, téléchargement journalisé" do
    submit(issue)
    sign_in("a.martin")
    get "/app/visits/#{participation.visit.public_id}", as: :json
    expect(response).to have_http_status(:ok), response.body.first(300)
    questionnaire = response.parsed_body.dig("visit", "questionnaires").sole
    expect(questionnaire["answers"]).to eq([ { "label" => "Plaque du véhicule", "value" => "VD 123 456" } ])
    document = questionnaire["documents"].sole
    get "/app/visits/#{participation.visit.public_id}/documents/#{document['id']}"
    expect([ response.status, response.media_type, response.headers["Cache-Control"] ]).to eq([ 200, "application/pdf", "no-store" ])
    expect(response.body.b).to start_with("%PDF")
    expect(with_tenant(acme) { AuditEvent.where(action: "visitor_document.downloaded").count }).to eq(1)
    delete "/app/session"
    sign_in("d.favre") # l'hôte de la visite y a accès
    get "/app/visits/#{participation.visit.public_id}/documents/#{document['id']}"
    expect(response).to have_http_status(:ok)
  end

  it "reprend les réponses sur le passage du kiosque et efface documents et réponses avec les données du visiteur", :midday do
    submit(issue)
    with_tenant(acme) do
      visitor_type.update!(flow: %w[identity host form summary], task_templates: []) # ni règlement ni tâches à l'arrivée
      participation.visit.update!(scheduled_at: 10.minutes.from_now)
    end
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") } } # QR de l'invitation
    expect(response).to have_http_status(:created), response.body
    expect(with_tenant(acme) { CheckIn.sole.answers }).to eq("vehicule" => "VD 123 456")
    with_tenant(acme) do
      expect(DataSubject.new(participation.visitor).export[:questionnaires].sole).to include(answers: { "vehicule" => "VD 123 456" })
      blob = participation.documents.sole.file.blob
      DataSubject.new(participation.visitor).erase!
      expect(VisitorDocument.count).to eq(0)
      expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
    end
  end

  it "efface documents et réponses quand la purge de conservation retire la visite (RGPD-02)" do
    submit(issue)
    with_tenant(acme) { RetentionRule.install_defaults!(acme) }
    travel 400.days do
      with_tenant(acme) do
        RetentionPurge.new.run!
        expect(VisitorDocument.count).to eq(0)
        expect(VisitVisitor.where.not(questionnaire_data: nil).count).to eq(0)
      end
    end
  end

  # G5 du 13/11 (MEDIUM) : un envoi refusé ne consomme pas le lien ; débit et taille du corps sont donc bornés.
  it "limite les envois à 10 par heure et par jeton (429), et refuse un corps de plus de 51 Mo avant de le lire (413)", :frozen_clock do
    token = issue
    11.times do |i| # adresses différentes : seul le plafond par jeton joue
      post "/visit/#{token}/questionnaire", params: { answers: { vehicule: "" } }, env: { "REMOTE_ADDR" => "10.0.0.#{i + 1}" }
    end
    expect(response).to have_http_status(:too_many_requests)
    post "/visit/#{issue}/questionnaire", headers: { "CONTENT_LENGTH" => (51 * 1024 * 1024 + 1).to_s }, env: { "REMOTE_ADDR" => "10.0.1.1" }
    expect(response).to have_http_status(:payload_too_large)
  end

  it "limite les envois à 10 par minute et par adresse, tous jetons confondus (429)", :frozen_clock do
    tokens = Array.new(11) { issue }
    tokens.each { |token| post "/visit/#{token}/questionnaire", params: { answers: { vehicule: "" } }, env: { "REMOTE_ADDR" => "10.0.2.1" } }
    expect(response).to have_http_status(:too_many_requests)
  end

  # Revue review_kio11_audit_vis13_photo du 13/11 (MEDIUM) : photo d'attestation prise au téléphone (24 Mpx) avec un
  # EXIF GPS témoin : acceptée, stockée ré-encodée à 2400 px au plus, sans EXIF ni GPS ; un PDF reste tel quel.
  def phone_photo_with_gps(width: 5712, height: 4284)
    base = Vips::Image.xyz(width, height)
    rgb = Vips::Image.bandjoin([ (base[0] / 23).cast(:uchar), (base[1] / 17).cast(:uchar), ((base[0] + base[1]) / 40).cast(:uchar) ])
    jpeg = rgb.jpegsave_buffer(Q: 70, strip: true)
    # EXIF minimal (TIFF petit-boutiste) : IFD0 → GPSInfo → GPSLatitudeRef « N » et GPSLatitude 46° 59′ 0″.
    tiff = "II".b + [ 42, 8 ].pack("vV") +
           [ 1 ].pack("v") + [ 0x8825, 4, 1, 26 ].pack("vvVV") + [ 0 ].pack("V") +
           [ 2 ].pack("v") + [ 1, 2, 2 ].pack("vvV") + "N\0\0\0".b + [ 2, 5, 3, 56 ].pack("vvVV") + [ 0 ].pack("V") +
           [ 46, 1, 59, 1, 0, 1 ].pack("V6")
    app1 = "\xFF\xE1".b + [ tiff.bytesize + 8 ].pack("n") + "Exif\0\0".b + tiff
    jpeg.byteslice(0, 2) + app1 + jpeg.byteslice(2, jpeg.bytesize)
  end

  def gps_fields(bytes) = Vips::Image.new_from_buffer(bytes, "").get_fields.grep(/GPS/i)

  it "accepte une photo de téléphone de 24 Mpx et la garde ré-encodée, 2400 px au plus, sans EXIF ni GPS" do
    photo = phone_photo_with_gps
    expect(photo.bytesize).to be < VisitorDocument::MAX_BYTES # la limite de 5 Mo du CDC ne change pas
    expect(gps_fields(photo)).not_to be_empty # témoin : la source porte bien un GPS
    expect(Vips::Image.new_from_buffer(photo, "").then { |i| [ i.width, i.height ] }).to eq([ 5712, 4284 ])

    submit(issue, documents: { assurance: file(photo, "IMG_0042.JPG", "image/jpeg") })
    expect(response).to have_http_status(:created), response.body
    stored = with_tenant(acme) { participation.reload.documents.sole.file.download }
    image = Vips::Image.new_from_buffer(stored, "")
    expect([ image.width, image.height ]).to eq([ 2400, 1800 ])
    expect(gps_fields(stored)).to be_empty
    expect(image.get_fields).not_to include("exif-data")
    expect(stored).not_to include("Exif\0\0".b)
  end

  # G5 Axionyx et revue secu_830575b du 13/11 : budget de décodage jugé sur l'en-tête, libvips jamais appelé pour un refus.
  def expect_refused_without_decoding(bytes, name, type, side)
    allow(Vips::Image).to receive(:thumbnail_buffer).and_call_original
    submit(issue, documents: { assurance: file(bytes, name, type) })
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.dig("fields", "document_assurance")).to include(side.to_s)
    expect(Vips::Image).not_to have_received(:thumbnail_buffer)
  end

  it "refuse une bombe de décompression (PNG uni de 8000 × 8000, 64 Mpx, quelques Ko) sans la décoder" do
    bomb = Vips::Image.black(8000, 8000).pngsave_buffer(compression: 9)
    expect(bomb.bytesize).to be < 1.megabyte
    expect_refused_without_decoding(bomb, "bombe.png", "image/png", 8000)
  end

  it "limite un PNG entrelacé et un JPEG progressif à 4096 px de côté, sans les décoder" do
    expect_refused_without_decoding(Vips::Image.black(5000, 3000).pngsave_buffer(interlace: true), "entrelace.png", "image/png", 4096)
    expect_refused_without_decoding(Vips::Image.black(5000, 3000).jpegsave_buffer(interlace: true), "progressif.jpg", "image/jpeg", 4096)
  end

  it "refuse un JPEG de base de plus de 8000 px de côté, et accepte un PNG entrelacé de 4096 px" do
    expect_refused_without_decoding(Vips::Image.black(8001, 10).jpegsave_buffer, "long.jpg", "image/jpeg", 8000)
    submit(issue, documents: { assurance: file(Vips::Image.black(4096, 100).pngsave_buffer(interlace: true), "a.png", "image/png") })
    expect(response).to have_http_status(:created), response.body
  end

  # Revue vis14_rec09 (LOW) : deux envois simultanés sur le dernier usage du lien, consume! lève après submit!. La
  # transaction annulée ne doit laisser aucun fichier sur le disque (donnée personnelle orpheline, jamais purgée) ni
  # effacer le document déjà déposé : ActiveStorage n'écrit et ne purge qu'au commit de la transaction englobante.
  it "n'écrit aucun fichier et garde le document déjà déposé quand l'envoi est annulé après le dépôt (course sur le dernier usage)" do
    token = issue(uses: 2)
    submit(token)
    expect(response).to have_http_status(:created)
    kept = with_tenant(acme) { participation.documents.sole.file.blob }
    stored = -> { Dir.glob(File.join(ActiveStorage::Blob.service.path_for("abcd").delete_suffix("/ab/cd/abcd"), "**", "*")).select { |f| File.file?(f) }.sort }
    before = stored.call
    allow_any_instance_of(VisitLink).to receive(:consume!).and_raise(ActiveRecord::RecordInvalid) # rubocop:disable RSpec/AnyInstance
    submit(token, documents: { assurance: file(pdf + "nouveau".b), certificat: file(pdf, "habilitation.pdf") })
    expect(response).not_to have_http_status(:created)
    expect(stored.call).to eq(before) # aucun fichier écrit
    with_tenant(acme) do
      expect(participation.documents.sole.file.blob).to eq(kept)
      expect(ActiveStorage::Blob.count).to eq(1)
      expect(kept.download).to eq(pdf) # l'ancien document reste lisible
      expect(AuditEvent.where(action: "questionnaire.submitted").count).to eq(1)
    end
  end

  # Revue d0809a2 : décodage saturé → 503 « réessayez » (Retry-After), rien gardé, lien non consommé.
  it "répond 503 à réessayer quand le décodage des images est saturé, sans rien garder ni consommer le lien", :aggregate_failures do
    allow(ImageBudget).to receive(:reencode).and_raise(ImageBudget::Busy)
    token = issue(uses: 1)
    submit(token, documents: { assurance: file(phone_photo_with_gps(width: 800, height: 600), "IMG.JPG", "image/jpeg") })
    expect(response).to have_http_status(:service_unavailable)
    expect(response.headers["Retry-After"]).to eq(ImageBudget::ACQUIRE_TIMEOUT.to_s)
    expect(response.parsed_body.dig("fields", "_base")).to include("réessayez")
    expect(with_tenant(acme) { participation.reload.documents.count }).to eq(0)
    allow(ImageBudget).to receive(:reencode).and_call_original
    submit(token, documents: { assurance: file(phone_photo_with_gps(width: 800, height: 600), "IMG.JPG", "image/jpeg") })
    expect(response).to have_http_status(:created) # le seul usage du lien est encore là
  end

  # Revue vis13_kio12video (LOW) : à la réception, une liste montre le libellé de l'option, un booléen Oui/Non.
  it "montre à la réception le libellé d'une option de liste et Oui ou Non, jamais la valeur brute", :aggregate_failures do
    with_tenant(acme) do
      create(:form_field, visitor_type: visitor_type, key: "nacelle", kind: "boolean", label_i18n: { "fr" => "Nacelle" })
      create(:form_field, visitor_type: visitor_type, key: "zone", kind: "list", label_i18n: { "fr" => "Zone" },
                          options: [ { "value" => "quai_b", "label_i18n" => { "fr" => "Quai B" } } ])
    end
    submit(issue, answers: { vehicule: "VD 123 456", nacelle: "true", zone: "quai_b" })
    expect(response).to have_http_status(:created), response.body
    sign_in("a.martin")
    get "/app/visits/#{participation.visit.public_id}", as: :json
    answers = response.parsed_body.dig("visit", "questionnaires").sole["answers"].to_h { |a| [ a["label"], a["value"] ] }
    expect(answers).to eq("Plaque du véhicule" => "VD 123 456", "Nacelle" => "Oui", "Zone" => "Quai B")
  end

  # Revue vis13_kio12video (LOW) : un champ supprimé du type après l'envoi du questionnaire n'est pas recopié au kiosque.
  it "ne reprend au kiosque que les réponses des champs encore au type", :midday do
    with_tenant(acme) { create(:form_field, visitor_type: visitor_type, key: "badge_ancien", kind: "text", label_i18n: { "fr" => "Ancien" }) }
    submit(issue, answers: { vehicule: "VD 123 456", badge_ancien: "B-12" })
    with_tenant(acme) do
      visitor_type.form_fields.find_by!(key: "badge_ancien").destroy!
      visitor_type.update!(flow: %w[identity host form summary], task_templates: [])
      participation.visit.update!(scheduled_at: 10.minutes.from_now)
    end
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") } } # QR de l'invitation
    expect(response).to have_http_status(:created), response.body
    expect(with_tenant(acme) { CheckIn.sole.answers }).to eq("vehicule" => "VD 123 456")
  end
end
