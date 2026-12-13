# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 F (point 17, geste final du 08/12 04h33, ROUGE : « Centré » paysage, l'écran défilait de
# 50 px, « Continuer sur mon téléphone » passait sous le pied et « Changer d'entreprise » était hors écran), KIO-01,
# KIO-14, CDC §7.5 (cibles ≥ 44 px), OPT-02 (iPad 1024×768 et 768×1024, bandeau de démonstration compris).
# Pour CHAQUE gabarit et CHAQUE orientation : l'accueil réel le plus chargé (site partagé : « Changer d'entreprise », et
# « Continuer sur mon téléphone » : 6 contrôles dans la carte), puis la carte ramenée à 1, 2… 6 choix : aucun contrôle hors
# de l'écran ni sous le pied, aucun défilement de la page, tous ≥ 44 px.
RSpec.describe "Kiosque : l'accueil tient dans l'écran, tous gabarits, 1 à 6 boutons (point 17)", :roles, type: :system do
  it_behaves_like "accueil en gabarit qui tient dans l'écran", "chromium"
end
