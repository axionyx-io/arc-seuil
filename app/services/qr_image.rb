# frozen_string_literal: true

require "rqrcode"

# Image d'un QR code (SVG en data URI, autorisé par la CSP img-src data:) : QR de sortie au récapitulatif (KIO-07),
# QR d'invitation dans les e-mails (VIS-03). La charge est toujours un jeton signé (QrToken), jamais un identifiant.
module QrImage
  # Zone de silence (marge blanche) de 4 modules tout autour, exigée par la norme du QR (ISO/IEC 18004) : sans elle, la
  # caméra d'une borne ou d'un téléphone lit mal le code (audit de recette du 17/11 : QR de présence
  # quasi sans marge). Tout QR d'Arc Seuil passe par ce module : SVG (kiosque, téléphone, Wi-Fi) et PNG (e-mails,
  # étiquette, présence des employés).
  QUIET_ZONE = 4

  module_function

  def svg(text, module_size: 6)
    RQRCode::QRCode.new(text, level: :m).as_svg(module_size: module_size, standalone: true, use_path: true, viewbox: true, fill: "ffffff", color: "000000",
                                                offset: module_size * QUIET_ZONE)
  end

  # PNG pour les e-mails (pièce jointe en ligne) : la plupart des messageries n'affichent pas un SVG. `quiet_zone` :
  # seule l'étiquette imprimée en prend une plus courte (LabelPdf#draw_qr, LABEL_QUIET_ZONE).
  def png(text, size: 300, quiet_zone: QUIET_ZONE)
    RQRCode::QRCode.new(text, level: :m).as_png(size: size, border_modules: quiet_zone).to_s
  end

  # Nombre de modules du QR d'un texte (côté du carré, sans zone de silence).
  def module_count(text) = RQRCode::QRCode.new(text, level: :m).modules.size

  def data_uri(text)
    "data:image/svg+xml;base64,#{Base64.strict_encode64(svg(text))}"
  end
end
