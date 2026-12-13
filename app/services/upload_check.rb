# frozen_string_literal: true

# Contrôle d'un fichier déposé avant stockage (ADM-03, ADM-06, ADM-07 ; plan du lot 1 §4.5) : le type est
# déterminé par les octets de tête, jamais par l'extension ni par le Content-Type annoncé par le navigateur,
# et la taille est bornée ; une image PNG ou JPEG plus large ou plus haute que `max_side` pixels est refusée
# (en-tête IHDR / SOF lu sans décoder l'image). Retourne un Result : content_type détecté, ou error (:blank,
# :too_large, :type, :dimensions).
module UploadCheck
  Result = Data.define(:content_type, :error) do
    def ok? = error.nil?
  end

  MAGIC = {
    "application/pdf" => "%PDF-".b,
    "image/png" => "\x89PNG\r\n\x1A\n".b,
    "image/jpeg" => "\xFF\xD8\xFF".b
  }.freeze
  SVG_HEAD = /\A(?:\xEF\xBB\xBF)?\s*(?:<\?xml[^>]{0,200}\?>\s*)?(?:<!--.{0,500}?-->\s*)*(?:<!DOCTYPE\s+svg[^>]{0,300}>\s*)?<svg[\s>]/mn

  MP4_BRANDS = [ "isom", "iso2", "iso4", "iso5", "iso6", "mp41", "mp42", "avc1", "M4V ", "dash" ].map(&:b).freeze
  MAX_SIDE = 4096
  JPEG_SOF = [ 0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF ].freeze

  module_function

  def call(file, allowed:, max_bytes:, max_side: MAX_SIDE)
    return Result.new(content_type: nil, error: :blank) if file.blank? || !file.respond_to?(:read)

    size = file.respond_to?(:size) ? file.size : nil
    return Result.new(content_type: nil, error: :too_large) if size && size > max_bytes

    head = read_head(file)
    return Result.new(content_type: nil, error: :blank) if head.empty?

    type = sniff(head)
    return Result.new(content_type: nil, error: :type) if type.nil? || !allowed.include?(type)

    if type.start_with?("image/") && type != "image/svg+xml"
      # Lecture bornée par la taille déjà contrôlée : un JPEG peut porter son SOF après un gros bloc EXIF.
      width, height = dimensions(type, read_head(file, max_bytes))
      return Result.new(content_type: nil, error: :dimensions) if width.nil? || height.nil? || width > max_side || height > max_side
    end

    Result.new(content_type: type, error: nil)
  end

  def sniff(head)
    MAGIC.each { |type, magic| return type if head.start_with?(magic) }
    # MP4 (KIO-12) : boîte « ftyp » en tête (taille sur 4 octets, puis « ftyp » et une marque connue).
    return "video/mp4" if head.byteslice(4, 4) == "ftyp".b && MP4_BRANDS.include?(head.byteslice(8, 4))
    "image/svg+xml" if head.match?(SVG_HEAD)
  end

  # Largeur et hauteur d'un PNG (IHDR) ou d'un JPEG (premier segment SOF), ou nil si illisible.
  def dimensions(type, bytes)
    return nil if bytes.bytesize < 24
    return bytes.byteslice(16, 8).unpack("NN") if type == "image/png" && bytes.byteslice(12, 4) == "IHDR"
    return nil unless type == "image/jpeg"

    jpeg_frame(bytes)&.drop(1)
  end

  # Marqueur du premier segment SOF d'un JPEG (0xC0 de base, 0xC2 progressif…), ou nil (VIS-13, ImageBudget).
  def jpeg_sof_marker(bytes) = jpeg_frame(bytes)&.first

  # [marqueur SOF, largeur, hauteur] du premier segment SOF, ou nil.
  def jpeg_frame(bytes)
    offset = 2
    while offset + 9 < bytes.bytesize
      return nil unless bytes.getbyte(offset) == 0xFF

      marker = bytes.getbyte(offset + 1)
      length = bytes.byteslice(offset + 2, 2).unpack1("n")
      return [ marker, *bytes.byteslice(offset + 5, 4).unpack("nn").reverse ] if JPEG_SOF.include?(marker)

      offset += 2 + length
    end
    nil
  end

  def read_head(file, bytes = 1024)
    file.rewind if file.respond_to?(:rewind)
    head = file.read(bytes).to_s.b
    file.rewind if file.respond_to?(:rewind)
    head
  end
end
