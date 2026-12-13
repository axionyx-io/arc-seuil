# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12, V2 point 18 (revue de 09c653d7, g4 ; décision d'Axionyx du 02/12 23h27). Une vidéo de
# consignes remplacée reste gardée tant qu'une version publiée conservée la cite (en service, programmée ou remplacée :
# retour arrière) ; plus citée par aucune (version annulée), la purge de nuit l'efface.
RSpec.describe SafetyVideoSweepJob do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "contractor") } }

  def attach!(content)
    with_tenant(acme) do
      type.safety_video.attach(io: StringIO.new(content), filename: "consignes.mp4", content_type: "video/mp4")
      type.reload.safety_video.blob
    end
  end

  def sweep! = described_class.perform_now(now: 2.hours.from_now)
  def exists?(blob) = ActiveStorage::Blob.exists?(blob.id)

  it "garde une vidéo remplacée tant qu'une version publiée (même remplacée) la cite" do
    v1 = attach!("video v1")
    KioskPublication.publish!(site_tenant, author: nil)
    attach!("video v2")
    KioskPublication.publish!(site_tenant, author: nil) # la version qui cite v1 est remplacée : retour arrière possible
    sweep!
    expect(exists?(v1)).to be(true)
  end

  it "purge une vidéo détachée que plus aucune version conservée ne cite (version programmée annulée)" do
    v1 = attach!("video v1")
    scheduled = KioskPublication.publish!(site_tenant, author: nil, at: 1.day.from_now)
    attach!("video v2")
    expect(exists?(v1)).to be(true) # citée par la version programmée : gardée
    KioskPublication.cancel!(scheduled, by: nil)
    sweep!
    expect(exists?(v1)).to be(false)
  end

  it "ne touche ni une vidéo attachée ni un fichier envoyé depuis moins d'une heure" do
    current = attach!("video v1")
    fresh = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("en cours"), filename: "consignes.mp4", content_type: "video/mp4")
    described_class.perform_now(now: 10.minutes.from_now)
    expect([ exists?(current), exists?(fresh) ]).to eq([ true, true ])
  end
end
