# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-01 (livraisons : enregistrer un colis, prévenir le destinataire, relance si non récupéré) :
# enregistrement par la réception (destinataire de l'annuaire de l'entité seulement, photo de l'étiquette ré-encodée
# sans métadonnées), e-mail au destinataire sans référence d'envoi (NOT-04), remise contre signature (empreinte figée,
# une seule fois), retour au transporteur, photo et signature servies à la réception seulement et journalisées.
RSpec.describe "Colis à l'accueil (OPT-01)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  def label_upload(width = 3000, height = 2000)
    jpeg = Vips::Image.black(width, height).add(128).cast(:uchar).bandjoin([ 90, 60 ]).jpegsave_buffer(Q: 90)
    Rack::Test::UploadedFile.new(StringIO.new(jpeg), "image/jpeg", true, original_filename: "IMG_0001.jpg")
  end

  def signature_data_url = "data:image/png;base64,#{Base64.strict_encode64(signature_png)}"

  def deliver_all
    ActionMailer::Base.deliveries.clear
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).find_each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
    ActionMailer::Base.deliveries.dup
  end

  def receive(recipient: "d.favre", label: nil)
    post "/app/parcels", params: { site: site.public_id, recipient: recipient, carrier: "La Poste", reference: "99.00.123456.78",
                                   label_photo: label }.compact
  end

  it "enregistre un colis avec l'étiquette réduite sans métadonnées, la référence chiffrée, et journalise" do
    sign_in("a.martin")
    receive(label: label_upload)
    expect(response).to have_http_status(:created)
    expect(response.parsed_body["parcel"]).to include("recipient" => "David Favre", "carrier" => "La Poste", "status" => "awaiting",
                                                      "notified" => true, "label_photo" => true)
    parcel = with_tenant(acme) { Parcel.sole }
    image = Vips::Image.new_from_buffer(with_tenant(acme) { parcel.label_photo.download }, "")
    expect([ image.width, image.height ].max).to eq(Parcel::LABEL_MAX_SIDE)
    expect(image.get_fields.grep(/exif|xmp|icc/)).to eq([])
    expect(parcel.read_attribute_before_type_cast(:reference)).not_to include("123456")
    expect(with_tenant(acme) { AuditEvent.find_by!(action: "parcel.received").after_data })
      .to eq("site" => site.public_id, "label_photo" => true) # jamais le transporteur, texte libre (revue 965f1d9)
  end

  it "accepte une photo de téléphone de 24 Mpx, réduite, et enregistre le colis même si l'avis échoue (un seul colis)" do
    sign_in("a.martin")
    receive(label: label_upload(5712, 4284))
    expect(response).to have_http_status(:created)
    image = Vips::Image.new_from_buffer(with_tenant(acme) { Parcel.sole.label_photo.download }, "")
    expect([ image.width, image.height ].max).to eq(Parcel::LABEL_MAX_SIDE)
    # « receive » est ici l'aide qui enregistre un colis : le matcher de RSpec est appelé par son nom complet.
    allow(Notifier).to RSpec::Mocks::Matchers::Receive.new(:email, nil).and_raise(StandardError, "messagerie en panne")
    receive
    expect(response).to have_http_status(:created)
    expect(response.parsed_body["parcel"]).to include("notified" => false)
    expect(with_tenant(acme) { Parcel.count }).to eq(2)
  end

  # V2-11 : UN seul message, l'accueil en copie ; sans adresse d'accueil réglée sur le site, la personne qui a
  # enregistré le colis (a.martin) est en copie (décision Q9). Détail des cas : spec/requests/app/parcel_copy_spec.rb.
  it "prévient le destinataire par e-mail, l'accueil en copie, sans la référence ni la photo" do
    sign_in("a.martin")
    receive(label: label_upload)
    mails = deliver_all
    expect(mails.map { |m| [ m.to, m.cc ] }).to eq([ [ [ "d.favre@acme.example" ], [ "a.martin@acme.example" ] ] ])
    expect(mails.first.subject).to eq("Un colis vous attend à l'accueil (Acme — siège)")
    expect(mails.first.text_part.decoded).to include("La Poste", "Acme — siège")
    expect(mails.first.text_part.decoded).not_to include("123456")
    expect(mails.first.attachments).to be_empty
  end

  it "sert la photo de l'étiquette à la réception sans cache, en journalisant, et liste la référence au poste" do
    sign_in("a.martin")
    receive(label: label_upload)
    parcel = with_tenant(acme) { Parcel.sole }
    get "/app/parcels/#{parcel.public_id}/label_photo"
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(with_tenant(acme) { AuditEvent.where(action: "parcel.label_viewed").count }).to eq(1)
    get "/app/parcels", params: { site: site.public_id }
    expect(response.parsed_body["awaiting"].map { |p| p["reference"] }).to eq([ "99.00.123456.78" ])
  end

  it "refuse un destinataire d'une autre entité, une étiquette qui n'est pas une image, et un site d'une autre entité" do
    sign_in("a.martin")
    receive(recipient: "g.meier")
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to have_key("recipient")
    receive(label: Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4 faux"), "image/jpeg", true, original_filename: "x.jpg"))
    expect(response.parsed_body["fields"]).to have_key("label_photo")
    globex_site = create(:site, name: "Globex — siège", tenants: [ globex ])
    post "/app/parcels", params: { site: globex_site.public_id, recipient: "d.favre", carrier: "DHL" }
    expect(response).to have_http_status(:not_found)
    with_tenant(acme) { expect(Parcel.count).to eq(0) }
    expect(Notification.unscoped.count).to eq(0)
  end

  it "remet le colis contre signature seulement, et journalise sans nom" do
    sign_in("a.martin")
    receive
    parcel = with_tenant(acme) { Parcel.sole }
    post "/app/parcels/#{parcel.public_id}/collect", params: { signature: "data:image/png;base64,AAAA" }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to have_key("signature")
    post "/app/parcels/#{parcel.public_id}/collect", params: { signature: signature_data_url, collector_name: "Zoé Collègue" }, as: :json
    expect(response.parsed_body["parcel"]).to include("status" => "collected", "signed" => true, "collector_name" => "Zoé Collègue",
                                                      "closed_by" => "Anne Martin")
    with_tenant(acme) do
      parcel.reload
      expect(parcel.signature_sha256).to eq(Digest::SHA256.hexdigest(parcel.signature.download))
      expect(AuditEvent.find_by!(action: "parcel.collected").after_data).to include("by_recipient" => false)
      expect(AuditEvent.find_by!(action: "parcel.collected").after.to_s).not_to include("Zoé")
    end
  end

  it "ne clôt un colis qu'une fois, sert la signature, et rend un autre colis au transporteur" do
    sign_in("a.martin")
    receive
    parcel = with_tenant(acme) { Parcel.sole }
    post "/app/parcels/#{parcel.public_id}/collect", params: { signature: signature_data_url }, as: :json
    post "/app/parcels/#{parcel.public_id}/collect", params: { signature: signature_data_url }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    post "/app/parcels/#{parcel.public_id}/return", as: :json
    expect(response).to have_http_status(:unprocessable_content)
    get "/app/parcels/#{parcel.public_id}/signature"
    expect(response.media_type).to eq("image/png")
    receive
    post "/app/parcels/#{with_tenant(acme) { Parcel.awaiting.sole }.public_id}/return", as: :json
    expect(response.parsed_body["parcel"]).to include("status" => "returned", "signed" => false)
    get "/app/parcels", params: { site: site.public_id }
    expect(response.parsed_body["awaiting"]).to eq([])
    expect(response.parsed_body["closed"].map { |p| p["status"] }).to contain_exactly("collected", "returned")
  end

  it "est réservé au poste d'accueil : un hôte ou la sécurité ne voit ni n'enregistre aucun colis" do
    sign_in("a.martin")
    receive
    parcel = with_tenant(acme) { Parcel.sole }
    %w[d.favre c.rossi].each do |login|
      sign_in(login)
      get "/app/parcels"
      expect(response).to have_http_status(:forbidden), login
      receive
      expect(response).to have_http_status(:forbidden), login
      get "/app/parcels/#{parcel.public_id}/label_photo"
      expect(response).to have_http_status(:forbidden), login
      post "/app/parcels/#{parcel.public_id}/collect", params: { signature: signature_data_url }, as: :json
      expect(response).to have_http_status(:forbidden), login
    end
    with_tenant(acme) { expect(Parcel.sole.status).to eq("awaiting") }
  end

  # Ligne 132 de review_LOW_OUVERTS : décodage saturé → 503 « réessayez » (Retry-After), aucun
  # colis enregistré ni annoncé ; le même envoi passe ensuite.
  it "répond 503 à réessayer quand le décodage des images est saturé, sans enregistrer ni annoncer le colis" do
    sign_in("a.martin")
    busy = RSpec::Mocks::Matchers::Receive.new(:reencode, nil) # « receive » est ici l'envoi d'un colis (assistant du fichier)
    allow(ImageBudget).to busy.and_raise(ImageBudget::Busy)
    receive(label: label_upload)
    expect([ response.status, response.headers["Retry-After"] ]).to eq([ 503, ImageBudget::ACQUIRE_TIMEOUT.to_s ])
    expect(response.parsed_body.dig("fields", "_base")).to include("réessayez")
    expect(with_tenant(acme) { [ Parcel.count, Notification.count, AuditEvent.where(action: "parcel.received").count ] }).to eq([ 0, 0, 0 ])
    allow(ImageBudget).to RSpec::Mocks::Matchers::Receive.new(:reencode, nil).and_call_original
    receive(label: label_upload)
    expect(response).to have_http_status(:created)
  end

  # Démo du 16/11 : l'écran ouvrait le premier site par ordre alphabétique (« Atelier ») alors que l'accueil travaille au
  # site par défaut de l'entité ; comme le registre, « Sur site » et l'urgence (App::BaseController#default_site).
  it "ouvre l'écran sur le site par défaut de l'entité, pas sur le premier par ordre alphabétique" do
    atelier = create(:site, name: "Acme — atelier", tenants: [ acme ]) # avant « siège » par ordre alphabétique
    site.site_tenant_for(acme).update_settings!(default_site: true)
    sign_in("b.keller")
    get "/app/parcels", as: :json
    expect(response.parsed_body.dig("site", "public_id")).to eq(site.public_id)
    expect(response.parsed_body["sites"].first["public_id"]).to eq(atelier.public_id)
    get "/app/parcels", params: { site: atelier.public_id }, as: :json
    expect(response.parsed_body.dig("site", "public_id")).to eq(atelier.public_id)
  end
end
