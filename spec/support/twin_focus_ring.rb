# frozen_string_literal: true

# Regeste clavier G 07/12 (M1) : mesure, dans la page, de l'anneau de focus du jumeau de tablette, porté par la coque
# (.tablet-twin__device) : contraste du ton extérieur (contour) contre le fond de la colonne, du ton intérieur (première
# ombre) contre la coque, épaisseur, et coque jamais mise à l'échelle. Partagé par Chromium et la passe WebKit.
module TwinFocusRing
  SCRIPT = <<~JS
    (() => {
      const lum = (c) => { const [r, g, b] = c.match(/[\\d.]+/g).slice(0, 3).map((v) => { v = v / 255;
        return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }); return 0.2126 * r + 0.7152 * g + 0.0722 * b; };
      const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((m, n) => m - n); return (y + 0.05) / (x + 0.05); };
      const d = document.querySelector(".tablet-twin__device"); const s = getComputedStyle(d);
      const page = getComputedStyle(document.querySelector("#studio-twin")).backgroundColor;
      const inner = (s.boxShadow.match(/rgba?\\([^)]*\\)/) || ["rgb(0, 0, 0)"])[0];
      const r = d.getBoundingClientRect();
      return { outer: Math.round(ratio(s.outlineColor, page) * 100) / 100, inner: Math.round(ratio(inner, s.backgroundColor) * 100) / 100,
               width: parseFloat(s.outlineWidth), unscaled: Math.abs(r.width - d.offsetWidth) < 1 };
    })()
  JS

  def twin_focus_ring = page.evaluate_script(SCRIPT)

  def expect_visible_twin_ring
    expect(page).to have_css(".tablet-twin__device--focused")
    ring = twin_focus_ring
    expect(ring).to include("unscaled" => true)
    expect([ ring["outer"], ring["inner"] ]).to all(be >= 3)
    expect(ring["width"]).to be >= 2
  end
end

RSpec.configure { |config| config.include TwinFocusRing, type: :system }
