# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-02 (QR personnel de présence), KIO-07, VIS-03 (QR de sortie et d'invitation). Audit de
# recette du 17/11 : le QR de présence était rendu quasi sans marge blanche (2 modules en PNG, aucune
# en SVG) ; la norme (ISO/IEC 18004) exige une zone de silence de 4 modules, sans laquelle la caméra lit mal le code.
RSpec.describe QrImage do
  let(:text) { "jeton-signe-de-test" }
  let(:modules) { RQRCode::QRCode.new(text, level: :m).modules.size }

  it "laisse 4 modules blancs autour du QR en SVG (kiosque, téléphone, Wi-Fi)" do
    svg = described_class.svg(text, module_size: 6)
    side = (modules + 8) * 6
    expect(svg).to include(%(viewBox="0 0 #{side} #{side}"), %(<rect width="#{side}" height="#{side}" x="0" y="0" fill="#ffffff"/>))
    expect(svg).to include("translate(24,24) scale(6)")
  end

  it "laisse au moins 4 modules blancs autour du QR en PNG (e-mails, étiquette, présence des employés)" do
    image = ChunkyPNG::Image.from_blob(described_class.png(text, size: 360))
    dark = ->(x, y) { ChunkyPNG::Color.r(image[x, y]) < 128 }
    first = (0...image.height).find { |y| (0...image.width).any? { |x| dark.(x, y) } }
    left = (0...image.width).find { |x| (0...image.height).any? { |y| dark.(x, y) } }
    module_px = image.width.to_f / (modules + 8)
    expect([ first, left ].min).to be >= (4 * module_px).floor
  end
end
