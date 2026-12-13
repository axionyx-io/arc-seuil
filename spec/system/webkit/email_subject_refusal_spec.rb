# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ACC-01 (WCAG 3.3.1), V2 point 15 (objet des e-mails). Lot après livraison, Axionyx 09/12 09h26.
RSpec.describe "E-mails : objet refusé, marqué et amené (WebKit)", :roles, :webkit, type: :system do
  it_behaves_like "objet d'e-mail refusé, marqué et amené"
end
