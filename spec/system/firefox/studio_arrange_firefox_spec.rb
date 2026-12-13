# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (point 17, CDC E2 glisser-déposer, E3). Firefox : souris et doigt.
RSpec.describe "Firefox : glisser-déposer des blocs de l'accueil (point 17)", :firefox, :roles, type: :system do
  before { driven_by :firefox_desktop }

  it_behaves_like "glisser-déposer des blocs sur la tablette simulée", "souris"
  it_behaves_like "glisser-déposer des blocs sur la tablette simulée", "doigt"
end
