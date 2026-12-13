# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : URG-01 (un passage ouvert par personne et par site), §10.1 (jeu de démonstration relançable chaque
# jour). Rouge de la passe 23h55 de bin/ci le 02/12 (nuit du mardi 05/01/2027) : le tirage du jour donnait le même visiteur
# à deux créneaux « présent » du même site (10:00 visiteur, 10:30 prestataire), et la deuxième arrivée heurtait l'index
# unique des passages ouverts. Le jeu ne tire jamais deux fois la même personne pour une même journée sur un même site.
RSpec.describe Seuil::Seeds::Showcase do
  before do
    stub_const("ENV", ENV.to_h.merge("SEUIL_DEMO_SSO_CLIENT_SECRET" => "secret-de-test",
                                     "SEUIL_DEMO_SSO_ISSUER" => "https://idp.example/realms/seuil-demo",
                                     "SEUIL_DEMO_SSO_DOMAIN" => "votre-entreprise.example"))
  end

  it "ne donne jamais la même personne à deux visites du jour sur un même site (05/01/2027, jour du rouge)" do
    zone = ActiveSupport::TimeZone["Europe/Zurich"]
    travel_to(zone.local(2027, 1, 5, 23, 55)) do
      expect { described_class.new.run }.to output.to_stdout
      today = zone.local(2027, 1, 5).all_day
      pairs = ActsAsTenant.without_tenant do
        VisitVisitor.joins(:visit).where(visits: { scheduled_at: today }).pluck("visits.site_id", :visitor_id)
      end
      expect(pairs.tally.select { |_, count| count > 1 }).to eq({})
    end
  end
end
