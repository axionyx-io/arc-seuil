# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10, SECU-06. Garde systémique du Journal : la collecte
# complète relevait « Système » écrit PENDANT une requête (acteur perdu) : e-mail mis en file pendant une connexion
# (double authentification, verrou du compte de secours) et échec de connexion sans identifiant saisi. L'acteur est
# écrit à l'écriture : « mailer » (Envoi d'e-mails) et « unknown » (Inconnu), jamais « system ».
RSpec.describe "Journal d'audit : acteur écrit à l'écriture (ADM-10)", :roles do
  let(:acme) { create(:tenant, :acme) }

  it "un e-mail mis en file sans acteur connu est écrit par l'envoi d'e-mails ; avec un compte, par ce compte" do
    with_tenant(acme) do
      Notifier.email(mailer: "AdminMailer", action: "two_factor_enrolled", to: "x@acme.example", locale: "fr", visit: nil, params: {})
      Current.user = create(:user, login: "b.keller")
      Notifier.email(mailer: "AdminMailer", action: "two_factor_enrolled", to: "y@acme.example", locale: "fr", visit: nil, params: {})
    ensure
      Current.user = nil
    end
    labels = with_tenant(acme) { AuditEvent.where(action: "notification.queued").order(:id).pluck(:actor_label) }
    expect(labels).to eq(%w[mailer b.keller])
  end

  it "un échec de connexion sans identifiant saisi est écrit « unknown », jamais « system »" do
    post "/app/session", params: { session: { login: "", password: "faux" } }
    expect(AuditEvent.unscoped.where(action: "session.login_failed").last&.actor_label).to eq("unknown")
  end
end
