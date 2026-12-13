# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-03, NOT-03, DISP-06 (LOW Axionyx sur 2d93bdd)
# L'administrateur voit sur l'écran Intégrations que le relais SMTP refuse ses identifiants (535) : état « mal
# configuré » et date du dernier refus, jamais l'identifiant ni le mot de passe du compte.
RSpec.describe "Administration : relais SMTP aux identifiants refusés (écran Intégrations)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "affiche l'alerte « identifiants refusés » avec sa date, puis la retire quand un e-mail repart par SMTP" do
    with_tenant(acme) { Seuil::Audit.record("messaging.misconfigured", actor: "messaging", after: { "transport" => "smtp", "code" => "535" }) }
    sign_in_through_ui("b.keller")
    click_link "Intégrations" # l'adresse tapée sert le JSON de l'écran (même chemin que l'API du back-office)
    alert = find("[data-testid='smtp-auth']")
    expect(alert).to have_content("Relais d'e-mails : identifiants refusés (dernier refus")
    expect(alert.text).to match(/\d/)
    expect(page).not_to have_content("SMTP_USER")
    expect_accessible("intégrations, alerte SMTP")
    with_tenant(acme) { Seuil::Audit.record("notification.sent", actor: "messaging", after: { "template" => "visitor_mailer.invitation", "transport" => "smtp" }) }
    click_link "E-mails"
    click_link "Intégrations"
    expect(page).to have_css("[data-testid='resilience']")
    expect(page).to have_no_css("[data-testid='smtp-auth']")
  end
end
