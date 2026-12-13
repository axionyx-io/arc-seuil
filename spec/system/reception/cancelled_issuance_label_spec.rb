# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-05, V2-13 (geste réel du 03/12 : une émission Exos ANNULÉE au passage en mode « numéro », jamais
# faite, s'affichait « Désactivé (simulation) » une fois l'entité revenue en mode « exos »). Son état est « Émission annulée
# (jamais émise) », distinct d'un badge émis puis désactivé (motif badge_mode, aucune référence externe).
RSpec.describe "Sur site : émission Exos annulée, jamais émise (REC-05, V2-13)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def present_with_badge(first, last, **badge)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: first, last_name: last)
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      check_in = create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago)
      Badge.create!(check_in: check_in, access_profile: "batiment", valid_until: 4.hours.from_now, adapter: "fake", **badge)
    end
  end

  it "dit « Émission annulée (jamais émise) », et « Désactivé » pour un badge émis puis retiré", :aggregate_failures do
    present_with_badge("Lise", "Meitner", sync_state: "deactivated", revoke_reason: "badge_mode", revoke_requested_at: 10.minutes.ago,
                                          deactivated_at: 10.minutes.ago)
    present_with_badge("Max", "Planck", sync_state: "deactivated", revoke_reason: "manual", external_ref: "EXT-2", issued_at: 1.hour.ago,
                                        revoke_requested_at: 5.minutes.ago, deactivated_at: 5.minutes.ago)
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Sur site" }
    lise = find("[data-testid='presence-rows'] tr", text: "Lise Meitner")
    expect(lise.find("[data-testid='badge-state']")).to have_text("Émission annulée (jamais émise)")
    expect(lise).to have_no_text("Désactivé")
    expect(find("[data-testid='presence-rows'] tr", text: "Max Planck").find("[data-testid='badge-state']")).to have_text("Désactivé (simulation)")
  end
end
