# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s
require Rails.root.join("db/seeds/demo").to_s

# Exigences couvertes : VIS-09, §7.5 (tour du CDC du 28/11, lot B) : des entreprises du jeu de démonstration portaient
# déjà « (fictive) » dans leur nom ; l'écran les affiche entre parenthèses après le visiteur et on lisait « Luca Ferrari
# (Usinage Service Sàrl (fictive)) ». Le bandeau dit déjà « données fictives » : aucune entreprise du jeu (présentation
# jeu de présentation, seeds de démonstration) ne contient de parenthèse.
RSpec.describe "Entreprises du jeu de démonstration (VIS-09)" do # rubocop:disable RSpec/DescribeClass
  def companies
    { "showcase.rb" => Seuil::Seeds::Showcase::COMPANIES + [ Seuil::Seeds::Showcase::EMERGENCY_VISITOR[:company] ],
      "demo.rb" => Seuil::Seeds::Demo::DEMO_VISITS.values.flatten(1).map { |row| row[2] } }
  end

  it "n'a aucune entreprise (visiteurs, transporteurs de colis) entre parenthèses ni marquée « fictive »" do
    expect(companies.values.flatten.size).to be >= 15
    offending = companies.flat_map { |file, names| names.grep(/[()]|fictif|fictive/i).map { |name| "#{file} : #{name}" } }
    expect(offending).to eq([])
  end
end
