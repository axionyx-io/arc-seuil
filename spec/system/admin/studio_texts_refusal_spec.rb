# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ACC-01 (WCAG 3.3.1), V2 point 15 (Studio › Textes). Démo 272f0f55, relecture2 08/12 17h42.
RSpec.describe "Studio › Textes : refus nommé du serveur (Chromium)", :roles, type: :system do
  it_behaves_like "refus nommé de l'onglet Textes du Studio"
end
