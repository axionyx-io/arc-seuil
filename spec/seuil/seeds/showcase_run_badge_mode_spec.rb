# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : V2-13 (décision d'Axionyx du 02/12 19h45 : la démonstration « Votre entreprise » en mode « numéro
# de badge saisi par l'accueil », l'option qu'Axionyx retient : « on va prendre l'option juste de mettre un numéro du badge »).
# Une démo POSÉE à neuf (base vide, `demo.sh reset`) naît en « numéro » par le défaut de la colonne (entité nouvelle) ; un
# passage suivant ne réécrit JAMAIS ce réglage (ADM-06, audit du 27/11 : un réglage de la démonstration est posé s'il
# manque, jamais écrasé) : un administrateur qui repasse la démo en « exos » le garde. La démo déjà installée passe en
# « numéro » une fois, à la bascule, par Axionyx (pas par le jeu).
RSpec.describe Seuil::Seeds::Showcase, "#run" do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }

  def seed! = expect { described_class.new.run(install: false) }.to output(/Démo : 2 entités/).to_stdout

  it "réglage « Badges » (V2-13) : démo posée à neuf en « numéro », jamais réécrite au passage suivant" do
    travel_to(zone.local(2026, 11, 17, 9, 0)) do
      seed!
      expect(Tenant.find_by!(slug: "demo").badge_mode).to eq("number")
      Tenant.find_by!(slug: "demo").update!(badge_mode: "exos") # choix d'un administrateur de la démo
      seed!
      expect(Tenant.find_by!(slug: "demo").badge_mode).to eq("exos")
    end
  end
end
