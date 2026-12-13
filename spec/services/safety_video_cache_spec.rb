# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12 (vidéo des consignes servie par plages) ; remarque de charge de la revue sécurité du
# 13/11 : le déchiffrement d'une vidéo (jusqu'à 30 Mo) ne se fait plus sous le verrou du cache, une autre vidéo déjà
# en cache est servie sans attendre.
RSpec.describe SafetyVideoCache do
  before { described_class.clear! }
  after { described_class.clear! }

  def blob(checksum, &download) = instance_double(ActiveStorage::Blob, checksum: checksum).tap { |b| allow(b).to receive(:download, &download) }

  it "sert une vidéo en cache pendant qu'une autre se déchiffre" do
    started = Queue.new
    release = Queue.new
    ready = blob("a") { "video-a" }
    described_class.fetch(ready)
    slow = blob("b") do
      started << true
      release.pop
      "video-b"
    end
    reader = Thread.new { described_class.fetch(slow) }
    started.pop
    served = begin
      Timeout.timeout(2) { described_class.fetch(ready) } # ne doit pas attendre le déchiffrement de « b »
    rescue Timeout::Error
      :attendu_le_verrou
    ensure
      release << true # le fil lent finit toujours, jamais de blocage de la suite
    end
    expect([ served, reader.value ]).to eq(%w[video-a video-b])
  end

  it "garde au plus deux vidéos, chacune 10 minutes, et ne relit pas une vidéo en cache" do
    calls = Hash.new(0)
    blobs = %w[a b c].to_h do |key|
      [ key, blob(key) do
        calls[key] += 1
        "video-#{key}"
      end ]
    end
    now = Time.current
    2.times { described_class.fetch(blobs["a"], now: now) }
    described_class.fetch(blobs["b"], now: now)
    described_class.fetch(blobs["c"], now: now) # « a » sort
    described_class.fetch(blobs["a"], now: now)
    described_class.fetch(blobs["c"], now: now + described_class::TTL + 1.second) # expirée : relue
    expect(calls).to eq("a" => 2, "b" => 1, "c" => 2)
  end

  # Revue 2bf648d (LOW) : à cache froid, les lectures simultanées d'une même vidéo ne la déchiffrent qu'une fois.
  it "ne déchiffre qu'une fois une vidéo demandée par plusieurs lectures simultanées à cache froid" do
    started = Queue.new
    release = Queue.new
    downloads = 0
    video = blob("c") do
      downloads += 1
      started << true
      release.pop
      "video-c"
    end
    readers = Array.new(4) { Thread.new { described_class.fetch(video) } }
    started.pop
    Timeout.timeout(5) { Thread.pass until readers.all? { |reader| reader.status == "sleep" } } # les 4 lectures attendent (état, pas délai)
    4.times { release << true } # une libération par lecture : une régression échoue au lieu de bloquer
    expect([ readers.map(&:value).uniq, downloads ]).to eq([ [ "video-c" ], 1 ])
  end
end
