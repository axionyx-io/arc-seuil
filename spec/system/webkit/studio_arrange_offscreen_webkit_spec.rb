# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (point 17, P5 garde-fous MESURÉS, E2 alternative ↑ ↓). Écart de la démo e33b6b0e
# (relecture2 08/12 15h16) : WebKit refusait tout déplacement quand la tablette simulée était hors de la vue.
RSpec.describe "Passe Safari (WebKit) : garde-fous du Studio, tablette simulée hors de la vue (point 17)", :roles, :webkit, type: :system do
  before { driven_by :webkit_desktop }

  it_behaves_like "garde-fous mesurés, tablette simulée hors de la vue"
end
