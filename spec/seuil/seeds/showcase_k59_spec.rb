# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : OPT-01, NOT-05 (ordre d'Axionyx du 28/11, lot C) : ce que le jeu de
# démonstration montre au client après la remise à neuf.
RSpec.describe Seuil::Seeds::Showcase do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }

  def seed!(install: false) = expect { described_class.new.run(install:) }.to output(/Démo : 2 entités/).to_stdout
  def demo = Tenant.find_by!(slug: "demo")

  # Le colis du jeu est PRÉVENU comme un colis enregistré à l'écran (avis par Notifier, au destinataire et à son
  # assistant) : jamais « Relances : non prévenu » à côté du colis du scénario. Rien de plus au passage suivant.
  it "prévient le destinataire du colis du jeu par Notifier, une seule fois" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) do
      seed!
      with_tenant(demo) do
        parcel = Parcel.awaiting.sole
        expect(parcel.notified_at).to be_present
        # V2-11 (Axionyx 02/12, décisions Q9/E4 d'Axionyx) : UN message, À = le destinataire, l'assistant (et l'accueil) en Cc.
        expect(Notification.order(:id).map { |n| [ n.template, n.recipient ] }).to eq(
          [ [ "parcel_mailer.parcel_received", User.find_by!(login: "demo.hote").email ] ]
        )
        expect(Notification.sole.cc).to eq([ User.find_by!(login: "demo.accueil").email ]) # liste exacte (contrôle du code)
      end
      seed!
      expect(with_tenant(demo) { Notification.count }).to eq(1) # V2-11 : un seul message par colis, rien de plus au passage suivant
      expect(with_tenant(Tenant.find_by!(slug: "demo-partenaire")) { Notification.count }).to eq(0)
    end
  end
end
