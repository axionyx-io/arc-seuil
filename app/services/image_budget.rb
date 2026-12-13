# frozen_string_literal: true

# Coût de décodage d'une image déposée sur une route PUBLIQUE (VIS-13, questionnaire ; revue secu_830575b et G5 Axionyx
# du 13/11) : le fichier est borné à 5 Mo, mais une image unie de grands côtés pèse peu et se décode en centaines de Mo.
# Tout se juge sur l'EN-TÊTE, avant le moindre décodage :
# - MAX_PIXELS (40 Mpx) au total et MAX_SIDE (8000) de côté ;
# - PNG entrelacé (Adam7) et JPEG progressif, que libvips doit décoder en entier : FULL_DECODE_MAX_SIDE (4096) ;
# - décodage par libvips en accès séquentiel avec réduction au chargement (thumbnail), DECODE_SLOTS (2) au plus en même
#   temps par processus ; les suivants attendent ACQUIRE_TIMEOUT (5 s) au plus, puis Busy (503 « réessayez ») : jamais un
#   fil Puma bloqué sans fin sous une rafale (revue d0809a2).
# La page réduit déjà l'image à 2400 px avant l'envoi : ces bornes ne refusent qu'un fichier qui n'en vient pas.
module ImageBudget
  MAX_PIXELS = 40_000_000
  MAX_SIDE = 8000
  FULL_DECODE_MAX_SIDE = 4096
  DECODE_SLOTS = 2
  ACQUIRE_TIMEOUT = 5 # secondes
  JPEG_BASELINE = [ 0xC0, 0xC1 ].freeze # SOF0 (de base) et SOF1 (séquentiel étendu) : lisibles avec réduction au chargement

  SEMAPHORE = Concurrent::Semaphore.new(DECODE_SLOTS)

  # Tous les créneaux de décodage pris plus de ACQUIRE_TIMEOUT : l'envoi est refusé sans rien écrire, à réessayer.
  class Busy < StandardError; end

  module_function

  # nil si l'image tient dans le budget, sinon la limite de côté qui s'applique (pour le message).
  def refusal(content_type, bytes)
    width, height = UploadCheck.dimensions(content_type, bytes)
    full = full_decode?(content_type, bytes)
    side = full ? FULL_DECODE_MAX_SIDE : MAX_SIDE
    return side if width.nil? || height.nil? || full.nil?
    return side if width > side || height > side || width * height > MAX_PIXELS

    nil
  end

  # PNG : octet d'entrelacement de l'IHDR ; JPEG : premier marqueur SOF (de base ou non) ; nil si illisible.
  def full_decode?(content_type, bytes)
    case content_type
    when "image/png" then bytes.bytesize > 28 ? bytes.getbyte(28) != 0 : nil
    when "image/jpeg"
      marker = UploadCheck.jpeg_sof_marker(bytes)
      marker && !JPEG_BASELINE.include?(marker)
    end
  end

  # Réduction à `max_side` (orientation appliquée, métadonnées retirées), au plus DECODE_SLOTS à la fois.
  def reencode(content_type, bytes, max_side)
    raise Busy unless SEMAPHORE.try_acquire(1, ACQUIRE_TIMEOUT)

    begin
      image = Vips::Image.thumbnail_buffer(bytes, max_side, height: max_side, size: :down)
      content_type == "image/png" ? image.pngsave_buffer(strip: true) : image.jpegsave_buffer(Q: 85, strip: true)
    ensure
      SEMAPHORE.release
    end
  end
end
