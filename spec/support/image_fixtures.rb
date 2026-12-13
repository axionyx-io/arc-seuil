# frozen_string_literal: true

require "zlib"

# En-têtes d'images minimales et valides pour les tests de dépôt (dimensions lues sans décoder l'image).
module ImageFixtures
  def fake_png(width = 4, height = 4)
    ihdr = "IHDR".b + [ width, height ].pack("NN") + "\x08\x02\x00\x00\x00".b
    "\x89PNG\r\n\x1A\n".b + [ 13 ].pack("N") + ihdr + [ Zlib.crc32(ihdr) ].pack("N") + "fictif".b
  end

  # Vrai PNG RGBA décodable : fond transparent, `ink` pixels opaques tracés en diagonale (signature au doigt).
  def signature_png(width = 300, height = 120, ink: 200)
    rows = Array.new(height) { Array.new(width * 4, 0) }
    ink.times do |i|
      x = i % width
      y = (i * height / ink.to_f).floor % height
      rows[y][(x * 4) + 3] = 255
    end
    SignaturePng.encode(width, height, 6, rows)
  end

  def fake_jpeg(width = 4, height = 4)
    app0 = "\xFF\xE0".b + [ 16 ].pack("n") + "JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00".b
    sof = "\xFF\xC0".b + [ 17, 8, height, width ].pack("nCnn") + "\x03\x01\x22\x00\x02\x11\x01\x03\x11\x01".b
    "\xFF\xD8".b + app0 + sof + "\xFF\xD9".b
  end
end

RSpec.configure { |config| config.include ImageFixtures }
