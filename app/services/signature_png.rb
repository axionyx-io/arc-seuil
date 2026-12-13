# frozen_string_literal: true

require "zlib"

# Contrôle et ré-encodage d'une signature au doigt (KIO-05, relecture b09), sans bibliothèque d'image : PNG
# 8 bits RGB ou RGBA non entrelacé, dimensions et taille décompressée bornées, flux décodé et défiltré, au moins
# INK_MIN pixels tracés (un PNG vierge est refusé), puis réécrit sous forme canonique (IHDR, IDAT, IEND) : aucun
# octet parasite, bloc auxiliaire ni contenu après IEND n'est conservé. Retourne les octets propres, ou nil.
module SignaturePng
  SIGNATURE = "\x89PNG\r\n\x1A\n".b
  MAX_SIDE = 2048
  MAX_RAW_BYTES = 8 * 1024 * 1024
  INK_MIN = 50
  CHANNELS = { 2 => 3, 6 => 4 }.freeze # type de couleur → octets par pixel (8 bits)

  module_function

  def clean(bytes)
    width, height, color_type, idat = parse(bytes.to_s.b)
    return nil if width.nil?

    channels = CHANNELS.fetch(color_type)
    raw = inflate(idat, (width * channels + 1) * height)
    return nil if raw.nil?

    rows = unfilter(raw, width * channels, height, channels)
    return nil if rows.nil? || ink(rows, channels) < INK_MIN

    encode(width, height, color_type, rows)
  end

  def parse(bytes)
    return nil unless bytes.start_with?(SIGNATURE)

    offset = SIGNATURE.bytesize
    header = nil
    idat = +"".b
    while offset + 8 <= bytes.bytesize
      length, type = bytes.byteslice(offset, 8).unpack("Na4")
      data = bytes.byteslice(offset + 8, length)
      return nil if data.nil? || data.bytesize != length

      case type
      when "IHDR" then header = data.unpack("NNCCCCC")
      when "IDAT" then idat << data
      when "IEND" then break
      end
      offset += 12 + length
    end
    width, height, depth, color_type, _compression, _filter, interlace = header
    return nil unless header && depth == 8 && interlace.zero? && CHANNELS.key?(color_type)
    return nil unless width.between?(1, MAX_SIDE) && height.between?(1, MAX_SIDE) && idat.bytesize.positive?

    [ width, height, color_type, idat ]
  end

  # Décompression bornée : jamais plus que la taille attendue (anti « bombe » de compression).
  def inflate(idat, expected)
    return nil if expected > MAX_RAW_BYTES

    inflater = Zlib::Inflate.new
    out = +"".b
    idat.each_char.each_slice(16_384) do |chunk|
      out << inflater.inflate(chunk.join)
      return nil if out.bytesize > expected
    end
    out.bytesize == expected ? out : nil
  rescue Zlib::Error
    nil
  ensure
    inflater&.close
  end

  def unfilter(raw, stride, height, bpp)
    previous = Array.new(stride, 0)
    Array.new(height) do |y|
      filter = raw.getbyte(y * (stride + 1))
      line = raw.byteslice((y * (stride + 1)) + 1, stride).bytes
      line.each_index do |i|
        left = i >= bpp ? line[i - bpp] : 0
        up = previous[i]
        up_left = i >= bpp ? previous[i - bpp] : 0
        line[i] = (line[i] + predictor(filter, left, up, up_left)) & 0xFF
      end
      previous = line
    end
  rescue ArgumentError
    nil
  end

  def predictor(filter, left, up, up_left)
    case filter
    when 0 then 0
    when 1 then left
    when 2 then up
    when 3 then (left + up) / 2
    when 4 then paeth(left, up, up_left)
    else raise ArgumentError, "filtre PNG inconnu"
    end
  end

  def paeth(left, up, up_left)
    p = left + up - up_left
    pa, pb, pc = (p - left).abs, (p - up).abs, (p - up_left).abs
    return left if pa <= pb && pa <= pc

    pb <= pc ? up : up_left
  end

  # Pixels tracés : opaques (alpha > 0) en RGBA, non blancs en RGB.
  def ink(rows, channels)
    rows.sum do |line|
      line.each_slice(channels).count { |pixel| channels == 4 ? pixel[3].positive? : pixel.take(3).any? { |c| c < 240 } }
    end
  end

  def encode(width, height, color_type, rows)
    payload = rows.map { |line| [ 0, *line ].pack("C*") }.join
    SIGNATURE + chunk("IHDR", [ width, height, 8, color_type, 0, 0, 0 ].pack("NNCCCCC")) +
      chunk("IDAT", Zlib::Deflate.deflate(payload, Zlib::BEST_COMPRESSION)) + chunk("IEND", "".b)
  end

  def chunk(type, data)
    [ data.bytesize ].pack("N") + type.b + data + [ Zlib.crc32(type + data) ].pack("N")
  end
end
