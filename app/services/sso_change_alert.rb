# frozen_string_literal: true

# Quatre yeux a posteriori sur la connexion unique (INT-09, LOW SECU-10 de seuil-secu10, décision Axionyx du 14/11) :
# qui règle le fournisseur d'identité ou ses domaines pourrait se connecter lui-même sous un autre compte de l'entité
# (risque accepté et nommé, ADR-0024 et guide d'administration). Chaque changement, déjà journalisé (sso.*), part aussi
# par e-mail à TOUS les AUTRES administrateurs actifs de l'entité : le changement ne passe pas inaperçu. Contenu
# minimal : nature du changement, domaine éventuel, heure ; ni l'auteur, ni l'émetteur, ni le secret (NOT-04) ; l'auteur
# se lit dans le journal d'audit. Une preuve d'opérateur (console) n'a pas d'auteur dans l'entité : tous sont prévenus.
module SsoChangeAlert
  CHANGES = %w[configured removed domain_added domain_verified domain_removed].freeze

  module_function

  def deliver(change, tenant: Current.tenant, domain: nil, actor: Current.user)
    raise ArgumentError, "changement inconnu" unless CHANGES.include?(change)

    at = Time.current.iso8601
    recipients = TenantAdmins.emails(tenant, except: actor)
    # Seul administrateur de l'entité : l'alerte lui revient, avec le rappel d'en nommer un second (revue de f7e1e95).
    sole = recipients.empty?
    recipients = TenantAdmins.emails(tenant) if sole
    recipients.each do |email|
      Notifier.email(mailer: "AdminMailer", action: "sso_changed", to: email, locale: tenant.default_locale, visit: nil,
                     params: { tenant: tenant, change: change, domain: domain, at: at, sole: sole })
    end
  end
end
