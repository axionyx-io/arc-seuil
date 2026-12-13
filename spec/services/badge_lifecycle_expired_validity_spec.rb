# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-05, REC-06 (audit neutre du 26/11 : un badge émis le 27/11 à 06:45 pour une visite finie la
# veille à 19:15 restait « Actif (simulation) » avec une validité déjà échue). Un badge dont l'échéance (fin prévue +
# marge, au plus 23 h 59 du jour) est déjà passée n'est jamais émis : automatique, rien ; manuel, refus lisible.
RSpec.describe BadgeLifecycle, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:contractor) { with_tenant(acme) { create(:visitor_type, :contractor) } }

  before do
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, badge_margin_min: 0).to_h)
  end

  def late_check_in
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: contractor, scheduled_at: 3.hours.ago, duration_min: 60, status: "arrived")
      create(:check_in, visit: visit, site: site, arrived_at: 3.hours.ago, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner"))
    end
  end

  it "n'émet pas de badge automatique ni manuel dont la validité est déjà échue" do
    check_in = late_check_in
    with_tenant(acme) do
      expect(described_class.auto_issue!(check_in)).to be_nil
      expect { described_class.issue!(check_in) }.to raise_error(ArgumentError, "validité échue")
      expect(Badge.where(check_in: check_in)).not_to exist
    end
  end
end
