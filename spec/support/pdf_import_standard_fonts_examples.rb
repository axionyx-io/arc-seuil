# frozen_string_literal: true

# Lot du 11/12, item 6 : un PDF à polices STANDARD non incorporées (Helvetica, Times-Roman, Courier ; fixture 97, sans
# aucun FontFile). Sans données, pdf.js prenait les polices du système (Firefox : Times « serré », Axionyx 11h37) ; il
# reçoit désormais les polices standard de pdf.js servies par nos fichiers (lib/pdf_import/standard_fonts.ts).
# Joué dans Chromium (suite), WebKit et Firefox (bin/webkit-pass) ; capture de l'aperçu dans
# tmp/recette/captures/pdf_import_polices_standard-<moteur>.png (preuve LOT1112_preuves/item6/).
RSpec.shared_examples "aperçu pdf.js juste avec les polices standard non incorporées" do |engine|
  let(:acme) { create(:tenant, :acme) }
  let!(:policy) { with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, body_i18n: { "fr" => "Ancien texte." }) } }

  # Encre par bande horizontale du premier tiers de la page : un bloc par famille (titre + deux lignes), aucun vide ;
  # puis la zone des symboles (Axionyx 12h06 : Symbol et ZapfDingbats dessinés).
  def ink_bands_and_capture(engine)
    bands, png = page.evaluate_script(<<~JS)
      (() => { const c = document.querySelector(".pdf-import__source canvas"); const d = c.getContext("2d").getImageData(0, 0, c.width, c.height).data;
        const rows = []; for (let y = 0; y < c.height; y++) { let n = 0; for (let x = 0; x < c.width; x++) if (d[(y * c.width + x) * 4] < 200) n++; rows.push(n); }
        const third = Math.floor(c.height * 0.33);
        const ink = (from, to) => rows.slice(Math.floor(from), Math.floor(to)).reduce((a, b) => a + b, 0);
        // Trois bandes du premier tiers (Helvetica, Times, Courier), puis la zone des symboles (Symbol, ZapfDingbats).
        return [[0, 1, 2].map((k) => ink(k * third / 3, (k + 1) * third / 3)).concat(ink(c.height * 0.34, c.height * 0.43)), c.toDataURL("image/png")]; })()
    JS
    Rails.root.join("tmp/recette/captures").mkpath
    File.binwrite(Rails.root.join("tmp/recette/captures/pdf_import_polices_standard-#{engine}.png"), Base64.decode64(png.split(",", 2).last))
    bands
  end

  before { map_groups!(acme) }

  it "Helvetica, Times, Courier, Symbol et ZapfDingbats, sans police dans le PDF : tout dessiné, texte repris entier (#{engine})" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    page.driver.with_playwright_page do |pw|
      chooser = pw.expect_file_chooser { find(".rt-editor", match: :first).find("[data-testid=rt-import-pdf]").click }
      chooser.set_files(Rails.root.join("spec/fixtures/pdf_import/97_polices_standard.pdf").to_s)
    end
    dialog = find("[data-testid=pdf-import] [role=dialog][aria-modal=true]", wait: 20)
    expect(dialog).to have_css(".pdf-import__source canvas")
    expect(ink_bands_and_capture(engine)).to all(be > 500)
    # Axionyx 11h37 : les polices standard de pdf.js, servies par NOS fichiers (même origine), jamais celles du système.
    fonts = page.evaluate_script(<<~'JS')
      performance.getEntriesByType("resource").map((e) => e.name).filter((n) => /\.(pfb|ttf)(\?|$)/.test(n))
    JS
    origin = page.evaluate_script("location.origin")
    expect(fonts.map { |url| File.basename(URI(url).path) }.join(" ")).to match(/LiberationSans-Regular/).and match(/FoxitSerif/).and match(/FoxitFixed/)
      .and match(/FoxitSymbol/).and match(/FoxitDingbats/)
    expect(fonts).to all(start_with(origin))
    text = dialog.find(".pdf-import__result .ProseMirror", wait: 10).text
    expect(text).to include("Consignes d'accueil", "Règlement intérieur", "Code du badge", "pièce d'identité", "Merci de rendre le badge en partant.")
    # Symbol et ZapfDingbats sans table Unicode : le symbole dessiné, jamais le code (revue de code 14h49, Axionyx 14h51).
    expect(text).to include("αβγδπ", "✔ ✓ ● ■")
    expect(text).not_to include("abgdp", "4 3 l n")
  end
end
