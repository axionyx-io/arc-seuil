# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-16
# Audit neutre du 26/11 : « Le pied de la borne n'indique pas l'entrée ». Sur un site à plusieurs entrées, la borne dit
# laquelle (dans la langue choisie) ; sur un site à une seule entrée, rien de plus.
RSpec.describe "Kiosque : entrée indiquée au pied de la borne", type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  it "montre l'entrée de la tablette quand le site en a plusieurs" do
    site.update!(entrances: [ site.entrance_list.first, { "key" => "quai", "name_i18n" => { "fr" => "Quai des livraisons", "en" => "Delivery dock" } } ])
    activate_kiosk(create(:kiosk, site: site, entrance_key: "quai"))
    expect(page).to have_css(".kiosk-site", text: "Acme — siège — Quai des livraisons")
  end
end
