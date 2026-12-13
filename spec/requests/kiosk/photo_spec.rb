# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-11 (photo du visiteur par la caméra de l'iPad, avec consentement explicite, désactivable
# par entité), RGPD-03 (consentement pour la photo), NOT-04 (jamais de photo dans un e-mail) : du kiosque au stockage
# chiffré, à la consultation par la réception (journalisée) et à la purge.
RSpec.describe "Kiosque : photo du visiteur (KIO-11)", :roles do
  let(:acme) { create(:tenant, :acme, photo_enabled: true) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) do
    with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" }.tap { |t| t.update!(flow: %w[identity host photo summary]) } }
  end
  let(:photo) { "data:image/jpeg;base64,#{Base64.strict_encode64(Vips::Image.black(320, 240).add(100).cast(:uchar).jpegsave_buffer)}" }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def arrive(**extra)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Léo", last_name: "Livreur" }, locale: "fr" }.merge(extra)
  end

  it "donne à la tablette le texte exact du consentement, et garde la photo consentie avec l'empreinte de ce texte" do
    get "/kiosk/state"
    tenant = response.parsed_body["tenants"].first
    expect(tenant["photo_enabled"]).to be(true)
    text = tenant.dig("photo_consent", "fr")
    expect(text).to include("Acme SA", "30 jours")

    arrive(photo: photo, photo_consent: true)
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      check_in = CheckIn.sole
      expect(check_in.photo).to be_attached
      expect(check_in.photo_consent_sha256).to eq(Digest::SHA256.hexdigest(text))
      raw = File.binread(ActiveStorage::Blob.service.path_for(check_in.photo.blob.key))
      expect(raw).not_to start_with("\xFF\xD8\xFF".b) # chiffrée au repos (SECU-01)
      expect(AuditEvent.where(action: "check_in.photo_taken").count).to eq(1)
    end
  end

  it "ne garde aucune photo sans consentement, et n'empêche jamais l'arrivée de celui qui refuse" do
    arrive(photo: photo, photo_consent: false)
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { CheckIn.sole.photo }).not_to be_attached
  end

  it "ignore toute photo quand l'entité ne l'a pas activée" do
    acme.update!(photo_enabled: false)
    get "/kiosk/state"
    expect(response.parsed_body["tenants"].first).to include("photo_enabled" => false, "photo_consent" => {})
    arrive(photo: photo, photo_consent: true)
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { CheckIn.sole.photo }).not_to be_attached
  end

  it "refuse une image illisible (retour à l'écran photo), sans rien enregistrer" do
    arrive(photo: "data:image/jpeg;base64,#{Base64.strict_encode64('pas une image')}", photo_consent: true)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to include("photo")
    expect(with_tenant(acme) { CheckIn.count }).to eq(0)
  end

  it "la montre à la seule réception (consultation journalisée), jamais dans l'e-mail à l'hôte, et la purge après 30 jours" do
    arrive(photo: photo, photo_consent: true)
    check_in = with_tenant(acme) { CheckIn.sole }
    mail = with_tenant(acme) { HostMailer.with(check_in: check_in).visitor_arrived.message }
    expect(mail.attachments).to be_empty
    expect([ mail.html_part.decoded, mail.text_part.decoded ].join).not_to include("/photo", "image/jpeg", "base64")

    sign_in("a.martin") # réception
    get "/app/check_ins/#{check_in.public_id}/photo"
    expect([ response.status, response.media_type, response.headers["Cache-Control"] ]).to eq([ 200, "image/jpeg", "no-store" ])
    get "/app/registry", params: { site: site.public_id }
    expect(response.parsed_body["rows"].sole["photo"]).to be(true)
    expect(with_tenant(acme) { AuditEvent.where(action: "check_in.photo_viewed").count }).to eq(1)
    delete "/app/session"

    sign_in("d.favre") # hôte : ni la photo, ni le lien
    get "/app/check_ins/#{check_in.public_id}/photo"
    expect(response.status).to be_in([ 403, 404 ])

    with_tenant(acme) { RetentionRule.install_defaults!(acme) }
    travel 31.days do
      with_tenant(acme) { RetentionPurge.new.run! }
      expect(with_tenant(acme) { check_in.reload.photo }).not_to be_attached
    end
  end

  it "s'active et se désactive par l'administrateur de l'entité, journalisé" do
    acme.update!(photo_enabled: false)
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { photo_enabled: true } }, as: :json
    expect(response.parsed_body.dig("tenant", "photo_enabled")).to be(true)
    expect(with_tenant(acme) { AuditEvent.where(action: "tenant.updated").last.after_data["fields"] }).to eq([ "photo_enabled" ])
    delete "/app/session"
    sign_in("a.martin") # réception : pas de paramétrage de l'entité
    patch "/app/admin/tenant", params: { tenant: { photo_enabled: false } }, as: :json
    expect(response.status).to be_in([ 403, 404 ])
    expect(acme.reload.photo_enabled).to be(true)
  end
end
