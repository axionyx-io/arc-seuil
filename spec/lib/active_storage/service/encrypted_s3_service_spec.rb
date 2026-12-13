# frozen_string_literal: true

require "rails_helper"
require "aws-sdk-s3"
require "active_storage/service/encrypted_s3_service"

# Exigences couvertes : PERF-06 (stockage objet partagé entre conteneurs web et workers), SECU-01 (fichiers chiffrés
# par l'application, ADR-0005). Le client S3 est remplacé par un magasin en mémoire (stub_responses du SDK) : on lit
# exactement ce que le fournisseur recevrait, paramètres compris. Le rejeu contre un vrai stockage S3 compatible
# (SeaweedFS local, chiffrement au repos vérifié sur son disque) est décrite dans docs/exploitation.md.
RSpec.describe ActiveStorage::Service::EncryptedS3Service do
  let(:objects) { {} }
  let(:puts) { [] }
  let(:client) do
    Aws::S3::Client.new(stub_responses: true, region: "eu-central-2", credentials: Aws::Credentials.new("a", "b")).tap do |c|
      c.stub_responses(:put_object, lambda do |ctx|
        puts << ctx.params.except(:body)
        objects[ctx.params[:key]] = ctx.params[:body].read.b
        {}
      end)
      c.stub_responses(:get_object, ->(ctx) { objects.key?(ctx.params[:key]) ? { body: objects[ctx.params[:key]] } : "NoSuchKey" })
    end
  end
  let(:options) { { bucket: "seuil-test", key: "cle-de-test-0123456789abcdef", region: "eu-central-2", access_key_id: "a", secret_access_key: "b" } }
  let(:service) { service_with }
  let(:photo) { "\xFF\xD8\xFF photo du visiteur Marie Curie".b }

  def service_with(**extra)
    described_class.new(**options, **extra).tap do |service|
      service.instance_variable_set(:@client, Aws::S3::Resource.new(client: client))
      service.instance_variable_set(:@bucket, Aws::S3::Resource.new(client: client).bucket("seuil-test"))
    end
  end


  it "n'envoie au fournisseur que du chiffré, demande son chiffrement au repos, et relit le clair" do
    service.upload("k1", StringIO.new(photo), checksum: OpenSSL::Digest::MD5.base64digest(photo))
    expect(objects["k1"]).not_to include("Marie Curie")
    expect(objects["k1"].bytesize).to eq(photo.bytesize + 28) # IV 12 + étiquette 16
    # Ni Content-MD5 (refusé avec le SSE par des stockages compatibles : BadDigest), mais la somme CRC32 du SDK.
    expect(puts.sole).to include(server_side_encryption: "AES256", content_type: "application/octet-stream",
                                 content_md5: nil, checksum_algorithm: "CRC32")
    expect(service.download("k1")).to eq(photo)
    expect(service.download_chunk("k1", 0..2)).to eq("\xFF\xD8\xFF".b)
    chunks = []
    service.download("k1") { |chunk| chunks << chunk }
    expect(chunks.join.b).to eq(photo)
  end

  it "refuse un objet recopié sous la clé d'un autre : la clé de l'objet est la donnée associée du chiffrement (C8)" do
    other = "\x89PNG signature de Pierre Curie".b
    service.upload("ka", StringIO.new(photo))
    service.upload("kb", StringIO.new(other))
    objects["ka"], objects["kb"] = objects["kb"], objects["ka"] # échange chez le fournisseur
    expect { service.download("ka") }.to raise_error(ActiveStorage::IntegrityError)
    expect { service.download_chunk("kb", 0..2) }.to raise_error(ActiveStorage::IntegrityError)
  end

  it "lit par tranches d'octets, sans couper un caractère multi-octet en le recomposant mal (C9)" do
    big = ("é" * 3.megabytes).b # 6 Mo, deux tranches de 5 Mo au plus
    service.upload("kc", StringIO.new(big))
    chunks = []
    service.download("kc") { |chunk| chunks << chunk }
    expect(chunks.map(&:bytesize)).to eq([ 5.megabytes, big.bytesize - 5.megabytes ])
    expect(chunks.join.b).to eq(big)
  end

  it "garde un réglage de chiffrement au repos explicite (KMS du fournisseur) donné dans storage.yml" do
    service_with(upload: { "server_side_encryption" => "aws:kms" }).upload("k4", StringIO.new(photo))
    expect(puts.sole).to include(server_side_encryption: "aws:kms")
  end

  it "refuse un objet altéré chez le fournisseur, une empreinte fausse à l'envoi et un objet absent" do
    service.upload("k2", StringIO.new(photo))
    objects["k2"].setbyte(20, objects["k2"].getbyte(20) ^ 1)
    expect { service.download("k2") }.to raise_error(ActiveStorage::IntegrityError)
    expect { service.upload("k3", StringIO.new(photo), checksum: "faux") }.to raise_error(ActiveStorage::IntegrityError)
    expect { service.download_chunk("absent", 0..1) }.to raise_error(ActiveStorage::FileNotFoundError)
  end

  it "ne donne jamais d'URL directe, de téléversement direct ni de composition (le fournisseur servirait du chiffré)" do
    service.upload("k5", StringIO.new(photo))
    expect { service.url("k5", expires_in: 60, filename: ActiveStorage::Filename.new("p.jpg"), disposition: :inline, content_type: "image/jpeg") }
      .to raise_error(NotImplementedError)
    expect { service.url_for_direct_upload("k", expires_in: 60, content_type: "x", content_length: 1, checksum: "c") }.to raise_error(NotImplementedError)
    expect { service.compose(%w[a b], "c") }.to raise_error(NotImplementedError)
    expect { described_class.new(**options, public: true) }.to raise_error(ArgumentError)
    expect { described_class.new(**options, key: "") }.to raise_error(ArgumentError)
  end
end
