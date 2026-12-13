# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17, V2 point 15 « tous les textes » (bloc Texte riche), passe Safari (WebKit).
RSpec.describe "Passe Safari (WebKit) : bloc Texte riche de l'accueil", :roles, :webkit, type: :system do
  before { driven_by :webkit_desktop }

  it_behaves_like "bloc Texte riche de l'accueil, du Studio à la tablette"
end
