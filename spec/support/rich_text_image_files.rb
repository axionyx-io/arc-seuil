# frozen_string_literal: true

# Fichiers d'image refusés pour les épreuves du dépôt d'images de l'éditeur (l10) : une vraie tête PNG à dimensions
# choisies (le serveur lit l'en-tête IHDR sans décoder), et un PNG plus lourd que la limite.
module RichTextImageFiles
  module_function

  def png_with_size(width, height)
    chunk = "IHDR".b + [ width, height, 8, 2, 0, 0, 0 ].pack("NNCCCCC")
    "\x89PNG\r\n\x1a\n".b + [ 13 ].pack("N") + chunk + [ Zlib.crc32(chunk) ].pack("N")
  end

  def heavy_png(bytes = RichTextAsset::MAX_BYTES + 1)
    head = png_with_size(10, 10)
    head + ("\0".b * (bytes - head.bytesize))
  end
end
