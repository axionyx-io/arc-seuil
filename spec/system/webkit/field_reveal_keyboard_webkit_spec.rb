# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, KIO-05, KIO-11, V2-2
# Réel de la revue de code du 12/12 sur a24b51ec (WebKit et Firefox 1024 × 768) : sur l'écran « Complétez », la saisie Téléphone
# restait coupée de 7,8 px au Tab (recentrage branché sur la seule fiche du « déjà venu·e »). Recentrage branché sur le
# cadre commun du kiosque : CHAQUE écran de saisie, parcouru au clavier sur toute la matrice de la revue de code, garde le bloc du champ
# atteint dans la partie visible (spec/support/kiosk_field_reveal_examples.rb).
RSpec.describe "Safari (WebKit) : chaque écran de saisie du kiosque au clavier, bloc du champ visible", :midday, :roles, :webkit, type: :system do
  include_context "with every kiosk input screen"

  before { driven_by :ipad_webkit_landscape }

  it "Tab puis Maj+Tab : aucun bloc de champ coupé, 10 écrans × matrice de la revue de code" do
    faults = every_input_screen_faults
    expect(faults).to eq([]), "#{faults.size} pas fautifs :\n#{faults.join("\n")}"
  end
end
