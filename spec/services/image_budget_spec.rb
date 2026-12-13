# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-13 (dépôt de documents sur une route publique : budget de décodage des images jugé sur
# l'en-tête — 40 Mpx, 8000 px de côté, 4096 pour un PNG entrelacé ou un JPEG progressif — et 2 décodages au plus à la
# fois ; G5 Axionyx et revue secu_830575b du 13/11).
RSpec.describe ImageBudget do
  it "juge le format et les dimensions sur l'en-tête seul" do
    baseline = Vips::Image.black(5712, 4284).jpegsave_buffer
    expect(described_class.full_decode?("image/jpeg", baseline)).to be(false)
    expect(described_class.refusal("image/jpeg", baseline)).to be_nil # 24 Mpx de base : accepté
    expect(described_class.full_decode?("image/jpeg", Vips::Image.black(64, 64).jpegsave_buffer(interlace: true))).to be(true)
    expect(described_class.full_decode?("image/png", Vips::Image.black(64, 64).pngsave_buffer(interlace: true))).to be(true)
    expect(described_class.full_decode?("image/png", Vips::Image.black(64, 64).pngsave_buffer)).to be(false)
    expect(described_class.refusal("image/jpeg", Vips::Image.black(7000, 7000).jpegsave_buffer)).to eq(8000) # 49 Mpx > 40
    expect(described_class.refusal("image/png", "\x89PNG\r\n\x1A\n".b)).to eq(8000) # en-tête tronqué : refusé
  end

  it "ne laisse jamais plus de deux décodages en même temps" do
    running = Concurrent::AtomicFixnum.new(0)
    peak = Concurrent::AtomicFixnum.new(0)
    allow(Vips::Image).to receive(:thumbnail_buffer) do
      now = running.increment
      peak.update { |value| [ value, now ].max }
      sleep 0.05
      running.decrement
      Vips::Image.black(8, 8)
    end
    Array.new(6) { Thread.new { described_class.reencode("image/jpeg", "".b, 2400) } }.each(&:join)
    expect(peak.value).to eq(2)
  end

  # Revue d0809a2 : jamais un fil bloqué sans fin ; créneaux pris plus de ACQUIRE_TIMEOUT → Busy, rien n'est décodé.
  it "refuse (Busy) après le délai d'attente quand les deux créneaux restent pris, puis décode de nouveau une fois libérés", :aggregate_failures do
    stub_const("ImageBudget::ACQUIRE_TIMEOUT", 0.2)
    allow(Vips::Image).to receive(:thumbnail_buffer).and_return(Vips::Image.black(8, 8))
    described_class::SEMAPHORE.acquire(described_class::DECODE_SLOTS)
    begin
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      expect { described_class.reencode("image/jpeg", "".b, 2400) }.to raise_error(described_class::Busy)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 2
      expect(Vips::Image).not_to have_received(:thumbnail_buffer)
    ensure
      described_class::SEMAPHORE.release(described_class::DECODE_SLOTS)
    end
    expect(described_class.reencode("image/jpeg", "".b, 2400)).to be_a(String)
  end
end
