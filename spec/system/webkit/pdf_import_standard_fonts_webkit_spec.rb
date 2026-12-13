# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 import PDF (aperçu pdf.js). Lot du 11/12, item 6 : Safari (WebKit).
RSpec.describe "Passe Safari (WebKit) : import PDF, polices standard non incorporées", :roles, :webkit, type: :system do
  it_behaves_like "aperçu pdf.js juste avec les polices standard non incorporées", "webkit"
end
