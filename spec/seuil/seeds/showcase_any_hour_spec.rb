# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : URG-01, REC-01, REC-08, §11 (instance de présentation). Contrôle d'Axionyx du 28/11 au soir (lot C,
# c4) : posé après 20 h, le jeu de démonstration plantait (« Duration min doit être supérieur à 0 ») : la visiteuse du jour
# (emergency_visitor_today!) arrivait à 19 h ou plus tard et sa durée « jusqu'au départ automatique » tombait à 0 ou en dessous.
# Le jeu se pose et repasse à TOUTE heure (installation puis passage horaire), sans visite de durée nulle, sans arrivée ni
# départ dans le futur, et sans présent resté sur le site après le départ automatique de 19 h qu'il aurait posé lui-même.
RSpec.describe Seuil::Seeds::Showcase do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }

  def seed! = expect { described_class.new.run }.to output(/Démo : 2 entités/).to_stdout

  [ [ 12, 7, 0 ], [ 12, 18, 0 ], [ 12, 20, 28 ], [ 12, 22, 30 ], [ 12, 23, 59 ], [ 13, 0, 5 ] ].each do |day, hour, minute|
    it format("se pose à %02d:%02d puis repasse une heure plus tard, sans visite invalide ni heure dans le futur", hour, minute) do
      now = zone.local(2026, 11, day, hour, minute)
      travel_to(now) { seed! }
      travel_to(now + 1.hour) { seed! }
      travel_to(now + 1.hour) do
        ActsAsTenant.without_tenant do
          expect(Visit.where(duration_min: ..0)).to be_empty
          expect(Visit.all.reject(&:valid?).map { |v| [ v.scheduled_at, v.errors.full_messages ] }).to eq([])
          expect(CheckIn.where("arrived_at > ?", Time.current)).to be_empty # « maintenant » même est permis (passage horaire)
          expect(CheckIn.where("left_at > ?", Time.current)).to be_empty
          expect(CheckIn.where.not(left_at: nil).select { |c| c.left_at < c.arrived_at }).to be_empty
          present = Visitor.all.find { |v| v.email == Seuil::Seeds::Showcase::EMERGENCY_VISITOR[:email] }
          today = CheckIn.where(visitor: present, arrived_at: zone.today.in_time_zone(zone).all_day).to_a
          close = zone.today.in_time_zone(zone).change(hour: 19)
          # Arrivée toujours avant le départ automatique ; partie à 19 h si elle a été posée après lui (avant, c'est le job
          # AutoCheckout de 19 h qui la fait partir, pas le jeu).
          today.each do |check_in|
            expect(check_in.arrived_at).to be < close
            expect(check_in.left_at).to be_nil.or eq(close)
          end
          expect(today.map(&:left_at)).to all(eq(close)) if now >= close
        end
      end
    end
  end
end
