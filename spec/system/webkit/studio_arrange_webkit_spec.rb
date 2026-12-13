# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (point 17, CDC E2 glisser-déposer AU DOIGT sur iPad, E3). Passe Safari : souris et doigt
# (évènements pointer de type « touch » dans la tablette simulée).
RSpec.describe "Passe Safari (WebKit) : glisser-déposer des blocs de l'accueil (point 17)", :roles, :webkit, type: :system do
  before { driven_by :webkit_desktop }

  it_behaves_like "glisser-déposer des blocs sur la tablette simulée", "souris"
  it_behaves_like "glisser-déposer des blocs sur la tablette simulée", "doigt"
end
