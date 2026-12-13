# frozen_string_literal: true

require "rails_helper"

RSpec.describe Site do
  it "peut être partagé par plusieurs entités (ADM-02)" do
    acme = create(:tenant, :acme)
    globex = create(:tenant, :globex)
    hall = create(:site, tenants: [ acme, globex ])
    expect(hall.reload.tenants).to contain_exactly(acme, globex)
    expect(hall).to be_shared
    expect(hall.site_tenants.find_by(tenant: acme)).to be_primary
  end

  it "refuse un fuseau horaire inconnu et un même rattachement en double" do
    expect(build(:site, time_zone: "Mars/Olympus")).not_to be_valid
    site = create(:site, tenants: [ create(:tenant) ])
    expect(build(:site_tenant, site: site, tenant: site.tenants.first)).not_to be_valid
  end

  it "refuse un nom de site avec retour à la ligne (sujet d'e-mail, .ics ; G5 PC2)" do
    expect(build(:site, name: "Hall\r\nBcc: x@evil.example")).not_to be_valid
    expect(build(:site, name: "Hall commun")).to be_valid
  end
end
