# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, V2-2
# Point 2, réel de la revue de code du 12/12 (WebKit) : fiche du « déjà venu » parcourue au clavier. Sur c9bc196f, le champ passait
# 4 px sous le pied collé (Tab) et 16 px au-dessus de la carte (Maj+Tab) ; sur 796e766c, l'aide sous E-mail et
# Téléphone restait coupée par le pied (12 px sur 26). Le BLOC entier du champ (libellé, champ, aide) tient entre le
# haut de la carte et le pied, sur toute la matrice de la revue de code (10 tailles et langues).
RSpec.describe "Passe Safari (WebKit) : fiche du « déjà venu » au clavier, bloc du champ entre le haut de la carte et le pied",
               :midday, :roles, :webkit, type: :system do
  include_context "with a complete returning visitor card"

  before { driven_by :ipad_webkit_landscape }

  it "Tab puis Maj+Tab : aucun bloc sous le pied ni au-dessus de la carte, matrice de la revue de code", :aggregate_failures do
    RETURNING_MATRIX.each_with_index do |(width, height, lang), i|
      with_page { |pw| pw.set_viewport_size(width: width, height: height) }
      open_card(lang, activate: i.zero?)
      sleep 0.5
      expect(keyboard_walk_faults).to eq([]), "#{width} × #{height} #{lang}"
      page.save_screenshot(Rails.root.join("tmp/recette/captures/webkit-v2-point2-fiche-clavier-#{width}x#{height}-#{lang}.png").to_s)
    end
  end
end
