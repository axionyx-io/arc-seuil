# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-03, §7.5 (tour du CDC du 28/11, lot B) : l'écran Entité annonce que la couleur principale
# s'applique au pass Wallet, mais l'aperçu du pass avait un en-tête gris ardoise (#56636b) au lieu de la couleur de
# l'entité. L'en-tête prend la couleur de l'entité, avec une encre (blanc ou noir) qui atteint l'AA ; le pass Apple
# généré porte la même couleur et la même encre.
RSpec.describe "Aperçu du pass Wallet aux couleurs de l'entité (OPT-03)", :midday, type: :system do
  # V2-8 (Axionyx 02/12, décision d'Axionyx) : pass Wallet coupé par défaut ; activé ici par l'entité.
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1e9183" }, wallet_pass: true) }
  let(:participation) do
    with_tenant(acme) do
      site = create(:site, name: "Acme — siège", tenants: [ acme ])
      visit = create(:visit, site: site, scheduled_at: 1.day.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: "Curie"))
    end
  end

  def rgb(hex) = "rgb(#{hex.delete('#').scan(/../).map { |c| c.to_i(16) }.join(', ')})"

  def head_colors
    page.evaluate_script(<<~JS)
      (() => { const s = getComputedStyle(document.querySelector(".wallet-pass__head")); return [s.backgroundColor, s.color]; })()
    JS
  end

  before { allow(Seuil::Demo).to receive(:enabled?).and_return(true) }

  it "en-tête de l'aperçu à la couleur de l'entité, texte lisible (AA)" do
    visit "/visit/wallet/#{WalletPass.link_token(participation)}/preview"
    expect(page).to have_css("[data-testid='wallet-preview'] .wallet-pass__head", text: "Acme SA")
    background, ink = head_colors
    expect(background).to eq(rgb("#1e9183"))
    expect(ink).to eq(rgb(ColorContrast.ink("#1e9183")))
    expect(ColorContrast.ratio("#1e9183", ColorContrast.ink("#1e9183"))).to be >= ColorContrast::AA
  end

  it "couleur claire : encre noire, jamais du blanc illisible ; même encre dans le pass Apple" do
    with_tenant(acme) { acme.update!(colors: { "primary" => "#f2c94c" }) }
    visit "/visit/wallet/#{WalletPass.link_token(participation)}/preview"
    expect(page).to have_css(".wallet-pass__head", text: "Acme SA")
    expect(head_colors).to eq([ rgb("#f2c94c"), rgb("#000000") ])
    config = WalletPass::Apple::Config.new(pass_type_id: "pass.example.seuil", team_id: "TEAM000001", certificate: nil, key: nil, wwdr: nil)
    json = with_tenant(acme) { WalletPass::Apple.new(participation, config: config).send(:pass_json) }
    expect(json).to include(backgroundColor: rgb("#f2c94c"), foregroundColor: rgb("#000000"), labelColor: rgb("#000000"))
  end
end
