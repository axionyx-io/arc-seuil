# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11 (révocation d'un kiosque), SECU-03 ; règle 5 (authentification), décision d'Axionyx du
# 28/11 21h48. Un administrateur qui révoque la borne de l'appareil qu'il utilise (même navigateur : cookie d'appareil de
# la borne) reçoit une confirmation explicite dans un panneau accessible ; Échap ou « Annuler » ne révoquent rien ;
# « Révoquer cet appareil » révoque et déconnecte la borne de cet appareil. C'est le SERVEUR qui désigne la borne
# courante (/kiosk/state authentifie le cookie). Une autre borne garde la confirmation habituelle. Audit inchangé.
RSpec.describe "Bornes : révoquer l'appareil utilisé demande une confirmation explicite (ADM-11)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:own_tablet) { create(:kiosk, site: site, name: "Tablette de l'administrateur") }
  let(:other_tablet) { create(:kiosk, :activated, site: site, name: "Tablette du hall") } # active ailleurs
  let(:dialogs) { [] }

  before do
    map_groups!(acme)
    other_tablet
    page.driver.with_playwright_page { |pw| pw.on("dialog", ->(dialog) { dialogs << dialog.message }) }
  end

  def row(name) = find("[data-testid='kiosks'] tr[data-kiosk=\"#{name}\"]")

  def revocations(kiosk) = with_tenant(acme) { AuditEvent.where(action: "kiosk.revoked", subject_type: "Kiosk", subject_id: kiosk.id).count }

  it "confirme dans un panneau la révocation de la borne de cet appareil ; Échap et Annuler ne révoquent rien" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- parcours entier de la confirmation
    activate_kiosk(own_tablet) # cet appareil est la borne « Tablette de l'administrateur »
    expect(page).to have_css("[data-testid='kiosk-screen']")
    sign_in_through_ui("b.keller")

    row("Tablette de l'administrateur").click_button("Révoquer")
    panel = find("[data-testid='kiosk-revoke-current'][role='dialog']")
    # La session d'administration reste ouverte : le texte ne dit jamais « déconnecté ».
    expect(panel).to have_text("Vous allez révoquer l'appareil que vous utilisez en ce moment. Cette tablette quittera le mode borne " \
                               "et devra être réactivée par un nouveau code ; votre session d'administration reste ouverte.")
    expect(panel.text).not_to include("déconnecté")
    expect(page.evaluate_script("document.activeElement.dataset.testid")).to eq("kiosk-revoke-current") # focus entré
    expect_accessible("confirmation de révocation de l'appareil courant")
    page.driver.with_playwright_page { |pw| pw.keyboard.press("Escape") }
    expect(page).to have_no_css("[data-testid='kiosk-revoke-current']")
    expect(page.evaluate_script("document.activeElement.textContent.trim()")).to eq("Révoquer") # focus rendu au bouton

    row("Tablette de l'administrateur").click_button("Révoquer")
    click_button "Annuler"
    expect(page).to have_no_css("[data-testid='kiosk-revoke-current']")
    expect([ own_tablet.reload.active?, revocations(own_tablet), dialogs ]).to eq([ true, 0, [] ])

    row("Tablette de l'administrateur").click_button("Révoquer")
    click_button "Révoquer cet appareil"
    expect(row("Tablette de l'administrateur").find("[data-testid='kiosk-status']")).to have_text("révoqué")
    expect([ own_tablet.reload.active?, revocations(own_tablet), dialogs ]).to eq([ false, 1, [] ])
    visit "/kiosk"
    expect(page).to have_button("Activer") # la borne de cet appareil quitte le mode borne
    visit "/app"
    expect(page).to have_css("[data-testid='kiosks']") # la session d'administration est restée ouverte
  end

  it "garde la confirmation habituelle pour une autre borne, sans panneau spécial" do
    activate_kiosk(own_tablet)
    expect(page).to have_css("[data-testid='kiosk-screen']")
    sign_in_through_ui("b.keller")
    row("Tablette de l'administrateur") # liste chargée, borne courante connue du serveur
    message = accept_confirm { row("Tablette du hall").click_button("Révoquer") }
    expect(message).to eq("Révoquer « Tablette du hall » ? La tablette devra être réactivée par un nouveau code.")
    expect(row("Tablette du hall").find("[data-testid='kiosk-status']")).to have_text("révoqué")
    expect(page).to have_no_css("[data-testid='kiosk-revoke-current']")
    expect(own_tablet.reload.active?).to be(true)
  end
end
