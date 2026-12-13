# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 (instantané immuable, au plus une version programmée, garanties portées par la base).
RSpec.describe KioskRelease do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  def release(attrs = {})
    with_tenant(acme) do
      described_class.create!({ site: site, number: (described_class.maximum(:number) || 0) + 1, state: "published",
                                publish_at: Time.current, snapshot: { "schema" => 1, "parts" => { "b" => 1, "a" => { "z" => 1, "y" => 2 } } } }.merge(attrs))
    end
  end

  it "scelle l'instantané en JSON canonique, empreinte indépendante de l'ordre des clés" do
    r = release
    expect(r.snapshot_sha256).to eq(described_class.digest("parts" => { "a" => { "y" => 2, "z" => 1 }, "b" => 1 }, "schema" => 1))
    expect(r.short_sha.size).to eq(16)
    expect(r).to be_intact
  end

  it "refuse un instantané sans schéma ni parts" do
    expect { release(snapshot: { "parts" => [] }) }.to raise_error(ActiveRecord::RecordInvalid)
  end

  it "refuse en base toute réécriture de l'instantané, de son empreinte ou de son numéro (trigger)" do
    r = release
    with_tenant(acme) do
      expect { described_class.where(id: r.id).update_all(snapshot: { "schema" => 1, "parts" => {} }) }.to raise_error(ActiveRecord::StatementInvalid, /immutable/)
      expect { described_class.where(id: r.id).update_all(snapshot_sha256: "0" * 64) }.to raise_error(ActiveRecord::StatementInvalid, /immutable/)
      expect { described_class.where(id: r.id).update_all(number: 99) }.to raise_error(ActiveRecord::StatementInvalid, /immutable/)
      expect { described_class.where(id: r.id).update_all(publish_at: 1.day.ago) }.to raise_error(ActiveRecord::StatementInvalid, /immutable/)
      expect { r.update!(state: "superseded", superseded_at: Time.current) }.not_to raise_error
    end
  end

  # Contrôle de code m5 : ni suppression, ni retour en arrière d'état (ADR-0031 « immuable »), même par le compte applicatif.
  it "refuse en base la suppression d'une version et tout retour en arrière d'état" do
    published = release
    cancelled = release(state: "scheduled", publish_at: 1.hour.from_now)
    with_tenant(acme) do
      expect { described_class.where(id: published.id).delete_all }.to raise_error(ActiveRecord::StatementInvalid, /immutable/)
      cancelled.update!(state: "cancelled", cancelled_at: Time.current)
      expect { described_class.where(id: cancelled.id).update_all(state: "published") }.to raise_error(ActiveRecord::StatementInvalid, /immutable/)
      expect { described_class.where(id: cancelled.id).update_all(state: "scheduled") }.to raise_error(ActiveRecord::StatementInvalid, /immutable/)
      published.update!(state: "superseded", superseded_at: Time.current)
      expect { described_class.where(id: published.id).update_all(state: "published") }.to raise_error(ActiveRecord::StatementInvalid, /immutable/)
      expect(described_class.count).to eq(2)
    end
  end

  it "laisse modifier l'heure d'une version programmée seulement" do
    r = release(state: "scheduled", publish_at: 1.hour.from_now)
    with_tenant(acme) { expect { r.update!(publish_at: 2.hours.from_now) }.not_to raise_error }
  end

  it "n'admet qu'une version programmée par entité et par site (index unique sur colonne générée)" do
    release(state: "scheduled", publish_at: 1.hour.from_now)
    expect { release(state: "scheduled", publish_at: 2.hours.from_now) }.to raise_error(ActiveRecord::RecordNotUnique)
    other = create(:site, tenants: [ acme ])
    expect { release(site: other, state: "scheduled", publish_at: 2.hours.from_now) }.not_to raise_error
  end

  it "choisit la version effective : la plus récente non annulée dont l'heure est passée", :frozen_clock do
    old = release(publish_at: 2.hours.ago)
    recent = release(state: "superseded", publish_at: 1.hour.ago)
    release(state: "cancelled", publish_at: 30.minutes.ago)
    release(state: "scheduled", publish_at: 1.minute.from_now)
    with_tenant(acme) do
      expect(described_class.effective(site)).to eq(recent)
      expect(described_class.effective(site, at: 90.minutes.ago)).to eq(old)
      expect(described_class.effective(site, at: 2.minutes.from_now).state).to eq("scheduled")
    end
  end
end
