# frozen_string_literal: true

require "rails_helper"
require "active_storage/service/encrypted_disk_service"

RSpec.describe ActiveStorage::Service::EncryptedDiskService do
  let(:root) { Dir.mktmpdir }
  let(:service) { described_class.new(root: root, key: "clé-de-test") }
  let(:content) { "contenu confidentiel #{SecureRandom.hex(64)}" }

  after { FileUtils.rm_rf(root) }

  it "écrit un fichier illisible sur disque et le restitue intact (SECU-01)" do
    service.upload("k1", StringIO.new(content), checksum: OpenSSL::Digest::MD5.base64digest(content))
    on_disk = File.binread(service.path_for("k1"))
    expect(on_disk).not_to include("confidentiel")
    expect(on_disk.bytesize).to eq(content.bytesize + 28)
    expect(service.download("k1")).to eq(content)
    expect(service.download_chunk("k1", 0..6)).to eq("contenu")
    chunks = []
    service.download("k1") { |c| chunks << c }
    expect(chunks.join).to eq(content)
  end

  it "refuse une empreinte fausse, un fichier altéré et une autre clé" do
    expect { service.upload("k2", StringIO.new(content), checksum: "faux") }.to raise_error(ActiveStorage::IntegrityError)
    service.upload("k3", StringIO.new(content))
    path = service.path_for("k3")
    altered = File.binread(path)
    altered.setbyte(-1, altered.getbyte(-1) ^ 0x01) # toujours un octet différent (remplacer par « ! » échouait 1 fois sur 256)
    File.binwrite(path, altered)
    expect { service.download("k3") }.to raise_error(ActiveStorage::IntegrityError)
    service.upload("k4", StringIO.new(content))
    other = described_class.new(root: root, key: "autre-clé")
    expect { other.download("k4") }.to raise_error(ActiveStorage::IntegrityError)
    expect { service.download("absent") }.to raise_error(ActiveStorage::FileNotFoundError)
  end

  it "désactive le téléversement direct et exige une clé" do
    expect { service.url_for_direct_upload("k", expires_in: 1, content_type: "x", content_length: 1, checksum: "c") }.to raise_error(NotImplementedError)
    expect { described_class.new(root: root, key: nil) }.to raise_error(ArgumentError)
  end
end
