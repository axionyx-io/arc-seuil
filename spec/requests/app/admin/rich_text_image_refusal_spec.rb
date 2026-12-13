# frozen_string_literal: true

# Exigences couvertes : V2 point 15 (images de l'éditeur). Revue de 453ce20e (l10, Axionyx 03h53) : chaque refus a son
# code (trop lourde, trop grande, pas une image), et les limites écrites dans les messages de l'écran, en trois langues,
# sont celles que le serveur applique (aucun écart possible entre le message et la règle).
require "rails_helper"

RSpec.describe "Back-office : refus d'une image de l'éditeur (V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  def upload(bytes)
    post "/app/admin/rich_text/assets", params: { image: Rack::Test::UploadedFile.new(StringIO.new(bytes), "image/png", original_filename: "photo.png") }
    [ response.status, response.parsed_body["details"] ]
  end

  it "donne un code par cause : trop lourde, trop grande, pas une image" do
    sign_in("b.keller")
    side = ImageBudget::MAX_SIDE + 1
    expect(upload(RichTextImageFiles.heavy_png)).to eq([ 422, [ "rich_text.image_too_large" ] ])
    expect(upload(RichTextImageFiles.png_with_size(side, 10))).to eq([ 422, [ "rich_text.image_dimensions" ] ])
    expect(upload("ceci n'est pas une image")).to eq([ 422, [ "rich_text.image_type" ] ])
  end

  it "contrôle dans le navigateur la même taille que le serveur (MAX_IMAGE_BYTES = RichTextAsset::MAX_BYTES)" do
    source = Rails.root.join("app/frontend/lib/rich_text/assets.ts").read
    bytes = source[/export const MAX_IMAGE_BYTES = ([\d\s*]+);/, 1]
    expect(bytes.split("*").map(&:to_i).reduce(:*)).to eq(RichTextAsset::MAX_BYTES)
  end

  it "écrit dans les messages de l'écran les limites du serveur, en FR, DE et EN" do
    mb = RichTextAsset::MAX_BYTES / 1.megabyte
    %w[fr de en].each do |locale|
      errors = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "rich_text", "errors")
      expect([ locale, errors["image_too_large"] ]).to match([ locale, include("#{mb} M") ])
      expect([ locale, errors["image_dimensions"] ]).to match([ locale, include(ImageBudget::MAX_SIDE.to_s) ])
    end
  end
end
