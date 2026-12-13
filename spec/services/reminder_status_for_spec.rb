# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-14, NOT-07, V2-9 P4 (l'écran Envois dit pour chaque rappel : envoyé, quand, ou POURQUOI pas).
# Base+1, contrôle du réel sur la démo (Axionyx, 07/12 17h49, point 9 ROUGE) : l'invitation d'une visite qui a
# EU LIEU (visiteur arrivé puis reparti) disait « Pas de rappel : visite annulée » ; ReminderStatus traitait tout statut
# autre que « attendue » comme une annulation. Une visite ou une participation annulée reste « annulée » ; une visite
# arrivée, partie ou absente donne la vraie raison de l'absence de rappel (jour même, heure passée, rappel coupé).
RSpec.describe ReminderStatus, ".for" do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  def invite(at:, created:)
    travel_to(created) do
      with_tenant(acme) do
        visit = create(:visit, site: site, scheduled_at: at)
        create(:visit_visitor, visit: visit, visitor: create(:visitor, email: "marie@radium.example"))
      end
    end
  end

  def mark(participation, status)
    with_tenant(acme) do
      participation.update_columns(status: status) # rubocop:disable Rails/SkipsModelValidations
      participation.visit.update_columns(status: status) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def status_of(participation, at:) = travel_to(at) { with_tenant(acme) { described_class.for(participation.reload) } }

  it "raison de l'absence de rappel d'une visite passée : visite du jour même, venue puis repartie : « jour même », jamais « annulée »" do
    participation = invite(at: zone.local(2026, 11, 13, 14, 0), created: zone.local(2026, 11, 13, 9, 0))
    %w[arrived left].each do |status|
      mark(participation, status)
      expect(status_of(participation, at: zone.local(2026, 11, 13, 15, 0))).to eq(state: "none", reason: "same_day")
    end
  end

  it "visite prévue d'avance, jamais rappelée, absente ou venue : « heure passée », jamais « annulée » ni « prévu »" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 0), created: zone.local(2026, 11, 10, 9, 0))
    %w[no_show arrived left].each do |status|
      mark(participation, status)
      expect(status_of(participation, at: zone.local(2026, 11, 13, 18, 0))).to eq(state: "none", reason: "too_late")
    end
    # Arrivée en avance, la veille du jour prévu : rien n'est plus « prévu » pour une visite déjà venue.
    mark(participation, "arrived")
    expect(status_of(participation, at: zone.local(2026, 11, 12, 9, 0))).to eq(state: "none", reason: "too_late")
  end

  it "visite annulée, ou participation annulée dans une visite attendue : « annulée »" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 0), created: zone.local(2026, 11, 10, 9, 0))
    mark(participation, "cancelled")
    expect(status_of(participation, at: zone.local(2026, 11, 11, 9, 0))).to eq(state: "none", reason: "cancelled")
    with_tenant(acme) do
      participation.visit.update_columns(status: "expected") # rubocop:disable Rails/SkipsModelValidations
    end
    expect(status_of(participation, at: zone.local(2026, 11, 11, 9, 0))).to eq(state: "none", reason: "cancelled")
  end

  # Lot après livraison (relecture2 08/12 21h46, démo ee4c52fa) : lu à 21:35 après l'heure réglée, l'écran disait
  # « Rappel prévu le 08/12 21:35 » (l'heure de lecture) alors que le rappel est parti à la passe de 21:45. L'heure
  # prévue est celle de la passe qui l'enverra : VisitReminderJob tourne tous les quarts d'heure (config/recurring.yml).
  it "rappel prévu : l'heure dite est celle de la passe qui l'enverra, jamais l'heure de lecture" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 0), created: zone.local(2026, 11, 10, 9, 0))
    expect(status_of(participation, at: zone.local(2026, 11, 12, 9, 0))).to include(state: "planned", at: zone.local(2026, 11, 12, 17, 0))
    expect(status_of(participation, at: zone.local(2026, 11, 12, 21, 35))).to include(state: "planned", at: zone.local(2026, 11, 12, 21, 45))
    expect(status_of(participation, at: zone.local(2026, 11, 12, 21, 45))).to include(state: "planned", at: zone.local(2026, 11, 12, 21, 45))
    # tm-m1 (revue de code ee67665f) : la passe suivante tomberait le JOUR de la visite (00:00), où VisitReminder ne rappelle
    # plus que les visites du lendemain : rien ne partira, donc jamais « prévu ».
    expect(status_of(participation, at: zone.local(2026, 11, 12, 23, 50))).to eq(state: "none", reason: "too_late")

    with_tenant(acme) do
      site_tenant = site.site_tenant_for(acme)
      site_tenant.update!(settings: site_tenant.site_settings.merge("reminder_at" => "17:05").to_h)
    end
    # Heure réglée hors quart d'heure : la passe qui suit (17:15), celle où VisitReminder voit l'heure atteinte.
    expect(status_of(participation, at: zone.local(2026, 11, 12, 9, 0))).to include(state: "planned", at: zone.local(2026, 11, 12, 17, 15))
  end
end
