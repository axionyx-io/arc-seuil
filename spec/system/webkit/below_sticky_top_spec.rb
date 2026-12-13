# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ACC-01 (WCAG 2.4.7, 2.4.11 focus non masqué ; 3.3.1), V2 points 15 et 16. Passe Safari (WebKit) ;
# la même liste passe en Chromium (spec/system/admin/below_sticky_top_spec.rb). Cas : spec/support/shared_examples/below_sticky_top.rb.
RSpec.describe "Sous ce qui est collé en haut (bandeau démo, barre) : passe Safari (WebKit)", :roles, :webkit, type: :system do
  it_behaves_like "posé sous ce qui est collé en haut"
end
