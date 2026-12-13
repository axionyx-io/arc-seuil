# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12 (consignes réglées par l'administrateur : texte, fréquence, vidéo courte).
RSpec.describe "Back-office : consignes de sécurité d'un type de visiteur (KIO-12)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:path) { "/app/admin/visitor_types/#{visitor_type.public_id}" }
  let(:mp4) { "\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isom".b + ("\x00".b * 64) }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def upload(bytes, name = "consignes.mp4")
    post "#{path}/safety_video", params: { video: Rack::Test::UploadedFile.new(StringIO.new(bytes), "video/mp4", true, original_filename: name) }
  end

  it "enregistre le texte et la fréquence, accepte une vidéo MP4, la retire, et journalise chaque changement" do
    patch path, params: { visitor_type: { safety_text_i18n: { fr: "Casque obligatoire." }, safety_frequency: "first" } }, as: :json
    expect(response.parsed_body["visitor_type"]).to include("safety_text_i18n" => { "fr" => "Casque obligatoire." }, "safety_frequency" => "first")
    upload(mp4)
    expect(response).to have_http_status(:ok), response.body
    expect(response.parsed_body.dig("visitor_type", "safety_video", "size")).to eq(mp4.bytesize)
    delete "#{path}/safety_video"
    expect(response.parsed_body.dig("visitor_type", "safety_video")).to be_nil
    expect(with_tenant(acme) { AuditEvent.where(action: "visitor_type.updated").map { |e| e.after_data["fields"] } })
      .to include(include("safety_text_i18n", "safety_frequency"), [ "safety_video" ])
  end

  it "refuse une vidéo qui n'en est pas une (octets de tête), trop lourde, et une fréquence inconnue" do
    upload("<html><script>alert(1)</script>", "piege.mp4")
    expect(response).to have_http_status(:unprocessable_content)
    stub_const("VisitorType::SAFETY_VIDEO_MAX_BYTES", 10)
    upload(mp4)
    expect(response).to have_http_status(:unprocessable_content)
    patch path, params: { visitor_type: { safety_frequency: "parfois" } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(with_tenant(acme) { visitor_type.reload.safety_video }).not_to be_attached
  end

  # G5 du 13/11 : le plafond global de 6 Mo refusait toute vidéo plus lourde avant le contrôleur (413).
  it "accepte une vidéo de plus de 6 Mo, jusqu'à 30 Mo, par tout le chemin de la requête" do
    upload(mp4 + ("\x00".b * 7.megabytes))
    expect(response).to have_http_status(:ok), response.body.first(200)
    expect(response.parsed_body.dig("visitor_type", "safety_video", "size")).to be > 7.megabytes
  end
end
