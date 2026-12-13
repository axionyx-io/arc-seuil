# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-11 (photo par la caméra, consentement explicite, désactivable par entité), RGPD-03
# (consentement pour la photo), SECU-01 (photo chiffrée au repos) : contrôle, ré-encodage et retrait des métadonnées.
RSpec.describe VisitorPhoto do
  let(:acme) { create(:tenant, :acme, photo_enabled: true) }
  let(:visitor_type) { with_tenant(acme) { create(:visitor_type, flow: %w[identity host photo summary]) } }

  # JPEG 1600×1200 avec un bloc EXIF portant un texte témoin (position GPS fictive).
  def jpeg_with_exif(width: 1600, height: 1200)
    jpeg = Vips::Image.black(width, height).add(128).cast(:uchar).bandjoin([ 90, 60 ]).jpegsave_buffer(Q: 90)
    exif = "Exif\x00\x00".b + "GPS-46.2044N-6.1432E-TEMOIN".b
    segment = "\xFF\xE1".b + [ exif.bytesize + 2 ].pack("n") + exif
    "data:image/jpeg;base64,#{Base64.strict_encode64(jpeg.byteslice(0, 2) + segment + jpeg.byteslice(2..))}"
  end

  it "ré-encode la photo consentie : 800 pixels au plus, aucune métadonnée d'origine" do
    data_url = jpeg_with_exif
    expect(Base64.decode64(data_url.split(",").last)).to include("TEMOIN")
    bytes = described_class.prepare(tenant: acme, visitor_type: visitor_type, data_url: data_url, consent: true)
    image = Vips::Image.new_from_buffer(bytes, "")
    expect([ image.width, image.height ]).to eq([ 800, 600 ])
    expect(bytes).not_to include("TEMOIN")
    expect(image.get_fields).not_to include("exif-data")
  end

  it "ne garde rien sans consentement, sans l'écran au parcours, ou quand l'entité ne l'a pas activée" do
    data_url = jpeg_with_exif
    expect(described_class.prepare(tenant: acme, visitor_type: visitor_type, data_url: data_url, consent: false)).to be_nil
    no_screen = with_tenant(acme) { create(:visitor_type, flow: %w[identity host summary]) }
    expect(described_class.prepare(tenant: acme, visitor_type: no_screen, data_url: data_url, consent: true)).to be_nil
    acme.update!(photo_enabled: false)
    expect(described_class.prepare(tenant: acme, visitor_type: visitor_type, data_url: data_url, consent: true)).to be_nil
  end

  it "refuse ce qui n'est pas un JPEG lisible et borné" do
    png = "data:image/jpeg;base64,#{Base64.strict_encode64(Vips::Image.black(10, 10).pngsave_buffer)}"
    [ "data:image/png;base64,AAAA", png, "data:image/jpeg;base64,#{Base64.strict_encode64("\xFF\xD8\xFFpas une image".b)}",
      "javascript:alert(1)" ].each do |data_url|
      expect { described_class.prepare(tenant: acme, visitor_type: visitor_type, data_url: data_url, consent: true) }
        .to raise_error(described_class::Invalid), data_url.first(40)
    end
    stub_const("VisitorPhoto::MAX_BYTES", 100)
    expect { described_class.prepare(tenant: acme, visitor_type: visitor_type, data_url: jpeg_with_exif, consent: true) }
      .to raise_error(described_class::Invalid)
  end

  it "cite l'entité et la durée de conservation réglée dans le texte du consentement" do
    with_tenant(acme) { RetentionRule.install_defaults!(acme) && RetentionRule.find_by!(data_type: "photos").update!(days: 14) }
    expect(described_class.consent_text(acme, :fr)).to include("Acme SA", "14 jours", "jamais envoyée par e-mail")
  end
end
