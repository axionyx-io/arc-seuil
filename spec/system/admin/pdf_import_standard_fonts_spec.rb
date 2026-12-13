# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 import PDF (aperçu pdf.js). Lot du 11/12, item 6 : polices standard de pdf.js
# servies par nos fichiers ; gardé ici (Chromium), dans spec/system/webkit et spec/system/firefox.
RSpec.describe "Import PDF : polices standard non incorporées", :roles, type: :system do
  it_behaves_like "aperçu pdf.js juste avec les polices standard non incorporées", "chromium"
end
