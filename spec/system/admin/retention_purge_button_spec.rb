# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-12, RGPD-02, §7.5 (WCAG 2.1 AA). Relecture du PDF du 28/11 (3.13, lot C, mineur c) : « Purger
# maintenant » paraissait gris foncé, comme un bouton désactivé. Purge à l'arrêt, le bouton est actif et se lit comme un
# bouton d'action de danger : fond rouge franc (teinte nettement saturée, jamais un gris), texte à 4,5:1 au moins, dans les
# deux thèmes.
RSpec.describe "Conservation : « Purger maintenant » lisible comme un bouton actif", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) { RetentionRule.install_defaults!(acme) }
  end

  def look
    page.evaluate_script(<<~JS)
      (() => {
        const b = Array.from(document.querySelectorAll("button")).find((el) => el.textContent.trim() === "Purger maintenant");
        const s = getComputedStyle(b);
        const rgb = (c) => c.match(/[\\d.]+/g).slice(0, 3).map(Number);
        const lum = (c) => { const [r, g, bl] = rgb(c).map((v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; });
          return 0.2126 * r + 0.7152 * g + 0.0722 * bl; };
        const [l1, l2] = [lum(s.backgroundColor), lum(s.color)].sort((a, b) => b - a);
        const [r, g, bl] = rgb(s.backgroundColor); const max = Math.max(r, g, bl), min = Math.min(r, g, bl);
        return { disabled: b.disabled, opacity: Number(s.opacity), contrast: (l1 + 0.05) / (l2 + 0.05),
                 saturation: max === 0 ? 0 : (max - min) / max, background: s.backgroundColor };
      })()
    JS
  end

  %w[light dark].each do |theme|
    it "thème #{theme} : actif, rouge franc, contrasté" do
      sign_in_through_ui("b.keller")
      page.execute_script("document.documentElement.dataset.theme = '#{theme}'")
      within("nav.sidebar") { click_link "Conservation des données" }
      expect(page).to have_button("Purger maintenant")
      page.execute_script("document.documentElement.dataset.theme = '#{theme}'")
      result = look
      FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
      page.save_screenshot(Rails.root.join("tmp/recette/captures/purger-#{theme}.png").to_s)
      expect(result).to include("disabled" => false, "opacity" => 1.0)
      expect(result["contrast"]).to be >= 4.5
      expect(result["saturation"]).to be >= 0.5, "fond #{result['background']} : un gris se lit comme désactivé"
    end
  end
end
