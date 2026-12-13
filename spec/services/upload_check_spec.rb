# frozen_string_literal: true

require "rails_helper"

RSpec.describe UploadCheck do
  def file(content) = StringIO.new(content.b)

  it "reconnaît PDF, PNG, JPEG et SVG par leurs octets de tête" do
    expect(described_class.sniff("%PDF-1.7".b)).to eq("application/pdf")
    expect(described_class.sniff("\x89PNG\r\n\x1A\nrest".b)).to eq("image/png")
    expect(described_class.sniff("\xFF\xD8\xFF\xE0".b)).to eq("image/jpeg")
    expect(described_class.sniff(%(<?xml version="1.0"?>\n<!-- logo -->\n<svg xmlns="http://www.w3.org/2000/svg">).b)).to eq("image/svg+xml")
    expect(described_class.sniff("<html><svg>".b)).to be_nil
  end

  it "refuse un type non autorisé quelle que soit l'extension annoncée" do
    result = described_class.call(file("GIF89a..."), allowed: %w[application/pdf], max_bytes: 1.megabyte)
    expect(result.error).to eq(:type)
    expect(described_class.call(file("%PDF-1.4"), allowed: %w[image/png], max_bytes: 1.megabyte).error).to eq(:type)
  end

  it "refuse un fichier trop volumineux ou vide, accepte un fichier conforme et le rembobine" do
    expect(described_class.call(file("%PDF-" + ("x" * 2048)), allowed: %w[application/pdf], max_bytes: 1024).error).to eq(:too_large)
    expect(described_class.call(file(""), allowed: %w[application/pdf], max_bytes: 1024).error).to eq(:blank)
    expect(described_class.call(nil, allowed: %w[application/pdf], max_bytes: 1024).error).to eq(:blank)
    io = file("%PDF-1.4 ok")
    result = described_class.call(io, allowed: %w[application/pdf], max_bytes: 1024)
    expect(result).to be_ok
    expect(io.read).to eq("%PDF-1.4 ok")
  end

  it "lit les dimensions PNG et JPEG sans décoder l'image et refuse plus de 4096 px de côté (relecture b03)" do
    expect(described_class.dimensions("image/png", fake_png(800, 600))).to eq([ 800, 600 ])
    expect(described_class.dimensions("image/jpeg", fake_jpeg(1024, 768))).to eq([ 1024, 768 ])
    allowed = %w[image/png image/jpeg]
    expect(described_class.call(file(fake_png(4096, 10)), allowed: allowed, max_bytes: 1.megabyte)).to be_ok
    expect(described_class.call(file(fake_png(4097, 10)), allowed: allowed, max_bytes: 1.megabyte).error).to eq(:dimensions)
    expect(described_class.call(file(fake_jpeg(10, 20_000)), allowed: allowed, max_bytes: 1.megabyte).error).to eq(:dimensions)
    expect(described_class.call(file("\x89PNG\r\n\x1A\nsans-entete".b), allowed: allowed, max_bytes: 1.megabyte).error).to eq(:dimensions)
  end

  it "refuse sans erreur un PNG tronqué et lit un JPEG dont le SOF suit un gros bloc EXIF (relecture b04)" do
    allowed = %w[image/png image/jpeg]
    expect(described_class.call(file(fake_png.byteslice(0, 21)), allowed: allowed, max_bytes: 1.megabyte).error).to eq(:dimensions)
    jpeg = fake_jpeg(640, 480)
    exif = "\xFF\xE1".b + [ 65_000 ].pack("n") + ("e" * 64_998).b
    padded = jpeg.byteslice(0, 2) + exif + exif + jpeg.byteslice(2..)
    expect(described_class.call(file(padded), allowed: allowed, max_bytes: 1.megabyte)).to be_ok
  end
end
