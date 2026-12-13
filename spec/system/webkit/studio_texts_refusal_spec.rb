# frozen_string_literal: true

require "rails_helper"

# Passe Safari (WebKit de Playwright). Exigences couvertes : ACC-01 (WCAG 3.3.1), V2 point 15 (Studio › Textes).
# Démo 272f0f55, relecture2 08/12 17h42.
RSpec.describe "Passe Safari (WebKit) : Studio › Textes, refus nommé du serveur", :roles, :webkit, type: :system do
  it_behaves_like "refus nommé de l'onglet Textes du Studio"
end
