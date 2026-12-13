# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-06, V2-13 (contrôle de code d'Axionyx du 03/12, majeur 2, régression c8). Un badge Exos
# DÉJÀ émis (badge physique actif) se désactive à la main depuis « Sur site » : en mode « exos » comme avant, et, après le
# passage de l'entité en mode « numéro », tant qu'il est actif (son état est montré, le bouton « Désactiver le badge »
# reste). Une émission jamais faite (annulée au passage) n'apparaît pas.
RSpec.describe "Sur site : désactiver à la main un badge Exos déjà émis (REC-06, V2-13)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:badge) do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner")
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      check_in = create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago)
      Badge.create!(check_in: check_in, access_profile: "batiment", sync_state: "issued", external_ref: "EXT-1", issued_at: 30.minutes.ago,
                    valid_until: 4.hours.from_now, adapter: "fake")
    end
  end

  before { map_groups!(acme) }

  after { SolidQueue::Job.where(class_name: "BadgeSyncJob", finished_at: nil).delete_all }

  def revoke_from_presence
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Sur site" }
    row = find("[data-testid='presence-rows'] tr", text: "Lise Meitner")
    expect(row).to have_css("[data-testid='badge-state'][data-state='issued']")
    row.find("[data-action='revoke-badge']").click
    expect(page).to have_css("[data-testid='presence-rows'] [data-state='deactivating']", wait: 10)
  end

  def revoked = with_tenant(acme) { badge.reload.attributes.slice("sync_state", "revoke_reason") }

  it "en mode « exos » (comportement d'avant)" do
    badge
    revoke_from_presence
    expect(revoked).to eq("sync_state" => "deactivating", "revoke_reason" => "manual")
  end

  it "après le passage en mode « numéro », tant que le badge est actif" do
    badge
    acme.update!(badge_mode: "number")
    revoke_from_presence
    expect(revoked).to eq("sync_state" => "deactivating", "revoke_reason" => "manual")
    expect(page).to have_css("[data-testid='badge-number-input']")
  end
end
