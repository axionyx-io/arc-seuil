# frozen_string_literal: true

require "rails_helper"

# Passe Safari (WebKit de Playwright). Exigences couvertes : ACC-01 (WCAG 3.3.1), V2 point 15 (corps riche des e-mails).
# Regeste ba07fed1, relecture2 18:17Z.
RSpec.describe "Passe Safari (WebKit) : e-mails, corps refusé, marqué et amené", :roles, :webkit, type: :system do
  it_behaves_like "corps d'e-mail refusé, marqué et amené"
end
