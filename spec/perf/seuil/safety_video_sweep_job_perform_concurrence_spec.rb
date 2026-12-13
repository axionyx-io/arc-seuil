# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12, V2 point 18 (recontrôle de 24b0d3e8 par Axionyx, 03/12 00h34). La purge nocturne des
# vidéos de consignes (SafetyVideoSweepJob) ne doit jamais supprimer une vidéo qu'une publication EN COURS fige :
# publish! la lit sous le verrou du site, la purge prend le même verrou et revérifie sous lui. Entrelacement forcé, hors
# transaction de test (chaque fil a sa connexion) : la publication a figé la vidéo A et n'a pas encore validé ;
# l'administrateur remplace A par B ; la purge passe. A doit rester, et la version publiée la cite.
RSpec.describe SafetyVideoSweepJob, "#perform (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:suffix) { SecureRandom.hex(4) }
  let(:tenant) { create(:tenant, name: "Purge #{suffix}", slug: "purge-#{suffix}") }
  let(:site) { create(:site, name: "Site purge #{suffix}", tenants: [ tenant ]) }
  let(:site_tenant) { site.site_tenant_for(tenant) }
  let(:type) do
    ActsAsTenant.with_tenant(tenant) do
      VisitorType.install_defaults!
      VisitorType.find_by!(key: "contractor").tap do |t|
        t.update!(flow: t.flow.include?("safety") ? t.flow : t.flow.insert(t.flow.index("summary"), "safety"))
      end
    end
  end

  def attach(name)
    ActsAsTenant.with_tenant(tenant) do
      type.safety_video.attach(io: StringIO.new("video #{name}"), filename: "#{name}.mp4", content_type: "video/mp4")
      type.reload.safety_video.blob.tap { |blob| blob.update_columns(created_at: 2.hours.ago) } # rubocop:disable Rails/SkipsModelValidations
    end
  end

  it "la vidéo figée par une publication pas encore validée n'est pas purgée ; la version la cite", :aggregate_failures do
    video_a = attach("a")
    frozen = Queue.new
    go = Queue.new
    # Contrat des parts §3 : freeze! est le nom que publish! appelle, ici comme dans le socle de G.
    allow(TextsPart).to receive(:freeze!).and_wrap_original do |original, *args, **kwargs|
      original.call(*args, **kwargs).tap { frozen << true; go.pop } # rubocop:disable Style/Semicolon
    end
    publisher = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection { KioskPublication.publish!(site_tenant, author: nil) }
    end
    Timeout.timeout(10) { frozen.pop }                 # la publication a figé A, rien n'est encore validé
    attach("b")                                       # l'administrateur remplace A : A est détachée
    sweeper = Thread.new { ActiveRecord::Base.connection_pool.with_connection { described_class.new.perform } }
    sleep 1
    sweep_waited = sweeper.alive?                     # sous le verrou de publish!, la purge attend
    go << true
    release = publisher.value
    sweeper.value
    expect(sweep_waited).to be(true)
    expect(ActiveStorage::Blob.exists?(video_a.id)).to be(true)
    expect(release.snapshot.dig("parts", "texts", "safety").values.pluck("video")).to include(video_a.key)
    expect(ActsAsTenant.with_tenant(tenant) { TextsPart.video_published?(video_a) }).to be(true)
  end

  it "sans publication en cours, la purge supprime toujours une vidéo que rien ne cite (aucun verrou qui bloque à tort)" do
    video_a = attach("a")
    attach("b")
    expect(described_class.new.perform).to eq(1)
    expect(ActiveStorage::Blob.exists?(video_a.id)).to be(false)
  end
end
