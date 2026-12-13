# frozen_string_literal: true

require "rails_helper"

RSpec.describe Tenant do
  it "reçoit un public_id UUID v7 et l'expose comme paramètre d'URL (ADR-0004)" do
    tenant = create(:tenant)
    expect(tenant.public_id).to match(HasPublicId::UUID_FORMAT)
    expect(tenant.to_param).to eq(tenant.public_id)
    expect(described_class.find_by_public_id!(tenant.public_id)).to eq(tenant)
  end

  it "ne change jamais de public_id" do
    tenant = create(:tenant)
    expect { tenant.update!(public_id: SecureRandom.uuid_v7) }.to raise_error(ActiveRecord::ReadonlyAttributeError)
  end

  it "exige un slug en minuscules et des langues supportées" do
    expect(build(:tenant, slug: "Acme SA")).not_to be_valid
    expect(build(:tenant, locales: %w[fr xx])).not_to be_valid
    expect(build(:tenant, locales: %w[de], default_locale: "fr")).not_to be_valid
    expect(build(:tenant, locales: %w[de], default_locale: "de")).to be_valid
  end

  it "remplit les langues par défaut" do
    tenant = create(:tenant, locales: nil, default_locale: nil)
    expect(tenant.locales).to eq(%w[fr de en])
    expect(tenant.default_locale).to eq("fr")
  end
end
