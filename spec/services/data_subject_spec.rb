# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-04 (effacement en une opération) × KIO-11 / RGPD-03 (photo consentie) : dans une visite
# PARTAGÉE (groupe), le passage signé de la personne qui demande l'effacement garde sa ligne (signature en ajout seul) mais
# perd sa photo, ses réponses, son badge et son Wi-Fi ; l'autre visiteur garde tout. L'export dit qu'une photo existe et
# quand le consentement a été donné.
RSpec.describe DataSubject do
  let(:acme) { create(:tenant, :acme, photo_enabled: true) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }

  def passage(visit, visitor, signed:)
    check_in = create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: 2.days.ago, answers: { "vehicule" => "VD 1" },
                                 photo_consent_at: 2.days.ago, photo_consent_sha256: "a" * 64)
    check_in.photo.attach(io: StringIO.new("jpeg"), filename: "visage.jpg", content_type: "image/jpeg")
    create(:badge, check_in: check_in)
    create(:wifi_credential, check_in: check_in)
    create(:signature, visitor: visitor, check_in: check_in, policy: Policy.first || create(:policy)) if signed
    check_in
  end

  it "efface photo, réponses, badge et Wi-Fi du passage signé d'une visite partagée, pour cette personne seulement" do
    with_tenant(acme) do
      ada = create(:visitor, first_name: "Ada", last_name: "Lovelace")
      charles = create(:visitor, first_name: "Charles", last_name: "Babbage")
      visit = create(:visit, site: hall, scheduled_at: 2.days.ago, status: "left")
      [ ada, charles ].each { |v| create(:visit_visitor, visit: visit, visitor: v) }
      signed = passage(visit, ada, signed: true)
      other = passage(visit, charles, signed: true)

      counts = described_class.new(ada).erase!

      signed.reload
      expect([ signed.photo.attached?, signed.data, Badge.where(check_in: signed).count, WifiCredential.where(check_in: signed).count ])
        .to eq([ false, nil, 0, 0 ])
      expect(ActiveStorage::Attachment.where(record_type: "CheckIn", record_id: signed.id)).to be_empty
      expect(counts).to include("check_ins_anonymized" => 1)
      expect(Visitor.find(ada.id).last_name).to eq(RetentionPurge::ANONYMOUS)
      other.reload
      expect([ other.photo.attached?, other.answers, Badge.where(check_in: other).count, WifiCredential.where(check_in: other).count ])
        .to eq([ true, { "vehicule" => "VD 1" }, 1, 1 ])
    end
  end

  it "supprime le passage non signé d'une visite partagée avec sa photo" do
    with_tenant(acme) do
      ada = create(:visitor)
      charles = create(:visitor)
      visit = create(:visit, site: hall, scheduled_at: 2.days.ago, status: "left")
      [ ada, charles ].each { |v| create(:visit_visitor, visit: visit, visitor: v) }
      unsigned = passage(visit, ada, signed: false)
      expect(described_class.new(ada).erase!).to include("check_ins_deleted" => 1)
      expect(CheckIn.exists?(unsigned.id)).to be(false)
      expect(ActiveStorage::Attachment.where(record_type: "CheckIn", record_id: unsigned.id)).to be_empty
    end
  end

  it "mentionne dans l'export la photo du passage et l'heure du consentement, jamais l'image" do
    with_tenant(acme) do
      ada = create(:visitor)
      visit = create(:visit, site: hall, scheduled_at: 2.days.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: ada)
      check_in = passage(visit, ada, signed: false)
      row = described_class.new(ada).export[:check_ins].sole
      expect(row).to include(photo: true, photo_consent_at: check_in.photo_consent_at.iso8601)
      expect(row.values.join).not_to include("jpeg")
    end
  end
end
