# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12, V2 point 18 (recontrôle de 33b55792 par Axionyx, 03/12 00h41, majeur). Remplacer,
# retirer, appliquer un modèle ou supprimer un type ne purge JAMAIS la vidéo sur place (ni en file) : une publication
# en cours peut l'avoir figée. Seul SafetyVideoSweepJob, chaque nuit et sous le verrou de publish!, supprime une vidéo
# que plus aucune version ne cite.
RSpec.describe "Back-office : une vidéo de consignes n'est supprimée que par le balayage de nuit", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:path) { "/app/admin/visitor_types/#{visitor_type.public_id}" }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def mp4(tag) = "\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isom".b + tag.b + ("\x00".b * 64)

  def upload(tag)
    post "#{path}/safety_video", params: { video: Rack::Test::UploadedFile.new(StringIO.new(mp4(tag)), "video/mp4", true, original_filename: "c.mp4") }
    expect(response).to have_http_status(:ok)
    with_tenant(acme) { visitor_type.reload.safety_video.blob }
  end

  def purge_jobs = SolidQueue::Job.where(class_name: "ActiveStorage::PurgeJob").count
  def sweep! = SafetyVideoSweepJob.new.perform(now: 2.hours.from_now)

  it "remplacer : l'ancienne vidéo existe encore, rien en file, jusqu'au balayage qui la supprime", :aggregate_failures do
    old = upload("v1")
    upload("v2")
    expect([ ActiveStorage::Blob.exists?(old.id), purge_jobs ]).to eq([ true, 0 ])
    expect(sweep!).to eq(1)
    expect(ActiveStorage::Blob.exists?(old.id)).to be(false)
  end

  it "retirer : la vidéo existe encore, rien en file, jusqu'au balayage", :aggregate_failures do
    old = upload("v1")
    delete "#{path}/safety_video"
    expect([ ActiveStorage::Blob.exists?(old.id), purge_jobs ]).to eq([ true, 0 ])
    expect(sweep!).to eq(1)
    expect(ActiveStorage::Blob.exists?(old.id)).to be(false)
  end

  it "appliquer un modèle sans vidéo et supprimer un type : rien sur place, le balayage supprime", :aggregate_failures do
    old = upload("v1")
    gone = with_tenant(acme) do
      VisitorTypeTemplate.apply!(create(:visitor_type, key: "sans_video"), visitor_type.reload)
      other = create(:visitor_type, key: "jetable").tap { |t| t.safety_video.attach(io: StringIO.new(mp4("v3")), filename: "c.mp4", content_type: "video/mp4") }
      other.safety_video.blob.tap { other.destroy! }
    end
    expect([ ActiveStorage::Blob.exists?(old.id), ActiveStorage::Blob.exists?(gone.id), purge_jobs ]).to eq([ true, true, 0 ])
    expect(sweep!).to eq(2)
  end
end
