# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-21, V2-22
# m2 du geste 7 (revue de code, 13/12) : « Serveur MySQL existant » doit déplier hôte, port et comptes dès le choix (Chromium).
RSpec.describe "Assistant d'installation, écran 2 : champs de la base existante dès le choix (Chromium)", type: :system do
  include_context "with the installer database step"

  before { driven_by :playwright }

  it "clic, clavier et retour du serveur, FR/DE/EN, 1280 et 390 px" do
    faults = database_mode_faults
    expect(faults).to eq([]), "#{faults.size} cas fautifs :\n#{faults.join("\n")}"
  end
end
