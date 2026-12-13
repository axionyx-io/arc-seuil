# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-05, §7.5 (tour du CDC du 28/11, lot B) : à la borne, l'écran d'identité cache le téléphone
# pour un type dont le champ « Téléphone » est « Masqué » (minimisation : seuls les champs nécessaires au type sont
# demandés). Type choisi PAR SA CLÉ (data-type : son libellé se renomme à l'écran) ; un type au téléphone « Optionnel »
# sert de témoin (le champ y paraît, la spec sait donc le voir). Gestes au doigt, tablette en paysage.
RSpec.describe "Borne : téléphone masqué à l'écran d'identité (RGPD-05)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    driven_by :ipad_landscape
    with_tenant(acme) do
      VisitorType.install_defaults!
      contractor = VisitorType.find_by!(key: "contractor")
      contractor.update!(name_i18n: { "fr" => "Intervenant maintenance", "de" => "Wartung", "en" => "Maintenance" })
      contractor.form_fields.find_by!(key: "phone").update!(requirement: "hidden")
      VisitorType.find_by!(key: "visitor").form_fields.find_by!(key: "phone").update!(requirement: "optional")
    end
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_css(selector)
    expect(page).to have_css(selector)
    with_page { |pw| pw.locator(selector).first.tap_point }
  end

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    with_page { |pw| pw.get_by_role("button", name: text).first.tap_point }
  end

  def identity_of(type_key)
    tap_button("Je n'ai pas de rendez-vous")
    tap_css("[data-type='#{type_key}']")
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='identity']")
    expect(page).to have_css("[data-field='first_name']").and have_css("[data-field='last_name']")
  end

  it "ne montre pas le téléphone pour un type où il est masqué, le montre pour un type où il est optionnel" do
    activate_kiosk(create(:kiosk, site: hall))
    tap_button("Français")
    tap_button("Acme SA")

    identity_of("contractor")
    expect(page).to have_no_css("[data-field='phone']")
    expect(page).to have_no_field("Téléphone")
    expect(page).to have_no_css("[data-field='sms_consent']")

    with_page { |pw| pw.get_by_role("button", name: "Retour").first.tap_point }
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='type']")
    tap_css("[data-type='visitor']")
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='identity']")
    expect(page).to have_css("[data-field='phone']").and have_field("Téléphone")
  end
end
