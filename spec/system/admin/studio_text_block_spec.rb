# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17, V2 point 15 « tous les textes » (bloc Texte de l'accueil riche, profil layout, partage
# Axionyx 08/12 06h47), E3 (tablette = simulation après Publier), décision 04h34 (aucun lien sur la tablette).
RSpec.describe "Studio : bloc Texte riche de l'accueil (point 17 / point 15)", :roles, type: :system do
  it_behaves_like "bloc Texte riche de l'accueil, du Studio à la tablette"
end
