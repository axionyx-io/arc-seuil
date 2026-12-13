# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17, V2 point 15 « tous les textes » (bloc Texte riche), Firefox.
RSpec.describe "Firefox : bloc Texte riche de l'accueil", :firefox, :roles, type: :system do
  before { driven_by :firefox_desktop }

  it_behaves_like "bloc Texte riche de l'accueil, du Studio à la tablette"
end
