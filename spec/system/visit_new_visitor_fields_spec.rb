# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-01 (pré-annonce), §7.5 (ergonomie, WCAG 2.1 AA). (ordre d'Axionyx du
# 28/11, lot C) : à « Nouvelle visite », le champ e-mail du visiteur était trop étroit (on ne lisait que
# « .exemple@visiteurs.example », début coupé) et les champs du visiteur n'avaient qu'un texte indicatif, sans libellé
# visible, qui disparaissait à la saisie. Une adresse de 32 caractères tient dans le champ, à 390, 768, 1024, 1280 et
# 1440 px, sans débordement de la page, et chaque champ a son libellé visible.
RSpec.describe "Nouvelle visite : champs du visiteur lisibles (VIS-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:address) { "marie-sklodowska@radiums.example" }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    # Sans type de visiteur, l'écran dit seulement qu'il en manque (constat c).
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def measure_script = <<~JS
    (() => {
      const row = document.querySelector(".visitor-row");
      const inputs = Array.from(row.querySelectorAll("input"));
      const email = row.querySelector("input[type=email]");
      const others = inputs.filter((i) => i !== email).map((i) => i.clientWidth);
      const labels = inputs.map((i) => {
        const label = i.id && document.querySelector(`label[for="${i.id}"]`);
        if (!label) return null;
        const r = label.getBoundingClientRect();
        return r.width > 2 && r.height > 2 ? label.textContent.trim() : null;
      });
      return { scroll: email.scrollWidth, client: email.clientWidth, others, labels,
               page: document.documentElement.scrollWidth, view: window.innerWidth };
    })()
  JS

  it "montre l'adresse entière et un libellé visible sur chaque champ, à chaque largeur" do
    sign_in_through_ui("b.keller")
    visit "/app#/visits/new"
    within("[data-testid='visitors']") { find("input[type=email]", match: :first).fill_in(with: address) }
    [ [ 390, 844 ], [ 768, 1024 ], [ 1024, 768 ], [ 1280, 900 ], [ 1440, 900 ] ].each do |width, height|
      page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: width, height: height) }
      m = page.evaluate_script(measure_script)
      page.execute_script("document.querySelector('[data-testid=visitors]').scrollIntoView({ block: 'center' })")
      page.save_screenshot(Rails.root.join("tmp/recette/captures/nouvelle_visite_visiteur_#{width}.png").to_s)
      expect(m["scroll"]).to be <= m["client"], "#{width} px : adresse coupée (#{m['scroll']} > #{m['client']})"
      expect(m["client"]).to be >= m["others"].max, "#{width} px : e-mail plus étroit que les autres champs (#{m['client']} < #{m['others']})"
      expect(m["labels"]).to eq([ "Prénom", "Nom", "Entreprise", "E-mail", "Téléphone" ]), "#{width} px"
      expect(m["page"]).to be <= m["view"], "#{width} px : débordement horizontal"
    end
    expect_accessible("/visits/new (champs du visiteur)")
  end
end
