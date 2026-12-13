# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 import PDF (aperçu pdf.js). Lot du 11/12, item 6 : Firefox.
RSpec.describe "Firefox : import PDF, polices standard non incorporées", :firefox, :roles, type: :system do
  before { driven_by :firefox_desktop }

  it_behaves_like "aperçu pdf.js juste avec les polices standard non incorporées", "firefox"
end
