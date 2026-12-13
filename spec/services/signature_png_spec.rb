# frozen_string_literal: true

require "rails_helper"

RSpec.describe SignaturePng do
  it "décode, contrôle et ré-encode une signature tracée (même image, forme canonique)" do
    clean = described_class.clean(signature_png)
    expect(clean).to start_with(described_class::SIGNATURE)
    expect(clean.scan(/IHDR|IDAT|IEND|tEXt/).uniq).to eq(%w[IHDR IDAT IEND])
    expect(described_class.clean(clean)).to eq(clean)
  end

  it "refuse un PNG vierge, trop peu tracé, faux ou trop grand, et retire tout octet parasite" do
    expect(described_class.clean(signature_png(ink: 0))).to be_nil
    expect(described_class.clean(signature_png(ink: 10))).to be_nil
    expect(described_class.clean(fake_png(300, 120))).to be_nil
    expect(described_class.clean("<svg/>")).to be_nil
    expect(described_class.clean(signature_png(3000, 10, ink: 100))).to be_nil
    trailing = signature_png + "<script>alert(1)</script>".b
    expect(described_class.clean(trailing)).not_to include("script")
  end

  it "refuse une bombe de décompression (IDAT bien plus grand que l'image annoncée)" do
    bomb = described_class.encode(10, 10, 6, Array.new(10) { Array.new(40, 255) })
    huge = described_class::SIGNATURE + described_class.chunk("IHDR", [ 10, 10, 8, 6, 0, 0, 0 ].pack("NNCCCCC")) +
           described_class.chunk("IDAT", Zlib::Deflate.deflate("\x00".b * 50_000_000)) + described_class.chunk("IEND", "".b)
    expect(described_class.clean(bomb)).to be_present
    expect(described_class.clean(huge)).to be_nil
  end
end
