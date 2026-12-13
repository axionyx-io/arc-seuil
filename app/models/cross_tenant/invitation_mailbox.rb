# frozen_string_literal: true

module CrossTenant
  # Pré-annonce depuis Outlook (INT-11, VIS-15) : la boîte dédiée est commune à l'installation ; seule lecture hors
  # portée = trouver l'ENTITÉ de l'organisateur. L'organisateur doit être l'expéditeur (From), un collaborateur actif
  # connu, avec dans l'entité la permission de pré-annoncer ses visites (visits.create_own ou visits.create_any). Une
  # adresse « boîte+slug@… » désigne l'entité ; sans elle, l'organisateur doit appartenir à une seule entité. Sinon :
  # rejet sans réponse (aucun e-mail ne part vers un expéditeur inconnu, aucun oracle). Rien d'une autre entité n'est lu.
  module InvitationMailbox
    Route = Data.define(:tenant, :user)

    module_function

    def route(parsed, mailbox_address:)
      return nil if parsed.organizer.blank? || parsed.organizer != parsed.from

      users = User.active.where(email: parsed.organizer).to_a
      return nil if users.empty?

      # Couples (compte actif, entité où il pré-annonce) pour cette adresse ; « boîte+slug » restreint à une entité.
      pairs = ActsAsTenant.without_tenant do
        RoleAssignment.includes(:tenant, :role).where(user_id: users.map(&:id))
                      .select { |a| a.tenant.active && pre_announces?(a.role) }.map { |a| [ a.user_id, a.tenant ] }.uniq
      end
      slug = tag(parsed.to, mailbox_address)
      pairs = pairs.select { |_, tenant| tenant.slug == slug } if slug
      return route_for(pairs, users) if pairs.size == 1

      # Deux comptes actifs à la même adresse sans désignation unique (revue review_int11_final_8fae58b, LOW) : AMBIGU,
      # rejeté comme un expéditeur inconnu et journalisé (sans l'adresse) ; jamais un choix arbitraire d'entité.
      if pairs.map(&:first).uniq.size > 1
        Seuil::Audit.record("inbound.ambiguous", actor: "mailbox", tenant: nil, after: { "accounts" => pairs.map(&:first).uniq.size })
      end
      nil
    end

    def route_for(pairs, users)
      user_id, tenant = pairs.first
      Route.new(tenant: tenant, user: users.find { |u| u.id == user_id })
    end

    def pre_announces?(role)
      (Array(role.permissions) & [ Seuil::Permissions::VISITS_CREATE_OWN, Seuil::Permissions::VISITS_CREATE_ANY ]).any?
    end

    # « visites+acme@exemple » quand la boîte est « visites@exemple » : « acme ».
    def tag(recipients, mailbox_address)
      local, domain = mailbox_address.to_s.downcase.split("@", 2)
      return nil if local.blank? || domain.blank?

      Array(recipients).filter_map { |address| address[/\A#{Regexp.escape(local)}\+([a-z0-9-]{1,64})@#{Regexp.escape(domain)}\z/, 1] }.first
    end
  end
end
