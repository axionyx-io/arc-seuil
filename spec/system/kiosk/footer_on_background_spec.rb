# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : §7.5-c, ADM-06
# Audit neutre du 26/11 : « pied de page gris posé sur l'image de fond » de la borne, contraste dépendant de l'image.
# Avec une image de fond, le pied de page porte son propre fond opaque : son contraste ne dépend plus de l'image.
RSpec.describe "Kiosque : pied de page lisible sur l'image de fond", type: :system do
  include ImageFixtures

  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  it "pose le nom du site sur un fond opaque, contraste d'au moins 4,5:1" do
    site.site_tenant_for(acme).background.attach(io: StringIO.new(fake_png(64, 64)), filename: "fond.png", content_type: "image/png")
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css(".kiosk-screen--background .kiosk-site", text: "Acme — siège")
    style = page.evaluate_script(<<~JS)
      (() => { const s = getComputedStyle(document.querySelector('.kiosk-site')); return [s.backgroundColor, s.color]; })()
    JS
    rgb = ->(css) { css.scan(/[\d.]+/).map(&:to_f) }
    background, color = style.map { |css| rgb.(css) }
    expect(background.fetch(3, 1.0)).to eq(1.0) # opaque
    lum = ->(c) { c.first(3).map { |v| v /= 255; v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055)**2.4 }.then { |r, g, b| (0.2126 * r) + (0.7152 * g) + (0.0722 * b) } }
    ratio = ([ lum.(background), lum.(color) ].max + 0.05) / ([ lum.(background), lum.(color) ].min + 0.05)
    expect(ratio).to be >= 4.5
  end
end
