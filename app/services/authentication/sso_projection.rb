# frozen_string_literal: true

module Authentication
  # Projection d'une identité de connexion unique VÉRIFIÉE (jeton OIDC ou assertion SAML) dans users, sso_identities et
  # role_assignments (INT-09). Mêmes règles pour les deux protocoles :
  # - identité = (fournisseur, émetteur, sujet) en empreinte HMAC ; jamais de rattachement par login à un compte
  #   d'annuaire ou de secours : login déjà porté par un autre compte → refus (sso_account_conflict) sans rien modifier ;
  # - le login doit appartenir à un domaine PROUVÉ du fournisseur : une entité ne crée jamais un compte au nom d'un
  #   domaine d'une autre ;
  # - rôles déduits des groupes, dans l'entité du fournisseur SEULEMENT (portée courante), par ses correspondances
  #   « <protocole>:<groupe> » (même anti-élévation que les groupes AD) ; source « sso_group », retirées quand le groupe
  #   disparaît ; aucun rôle → refus.
  class SsoProjection
    include Outcomes

    MAX_GROUPS = 500
    EMAIL = /\A[^@\s]{1,64}@[^@\s]{4,253}\z/

    def initialize(ip: nil, user_agent: nil)
      @ip = ip
      @user_agent = user_agent
    end

    def call(provider, login:, subject:, name:, email:, groups:)
      login = login.to_s.strip.downcase
      return fail!("sso", :sso_domain_mismatch) unless login.match?(EMAIL) && provider.domains.verified.exists?(domain: login.split("@", 2).last)
      return fail!(login, :sso_subject) if subject.to_s.empty? || subject.to_s.length > 255
      # Entité suspendue (facturation, édition Cloud ; G5 Axionyx du 14/11 10h32) : la connexion d'un compte existant reste
      # permise, la création d'un NOUVEAU compte (provisionnement) étend l'entité et attend la levée de la suspension.
      return fail!(login, :sso_suspended) if new_identity?(provider, subject.to_s) && Seuil::Extensions.for(:billing).suspended?(provider.tenant)

      user = ActiveRecord::Base.transaction do
        user = account_for(provider, subject.to_s, login, name: name, email: email)
        sync_roles(user, provider, groups) if user&.active
        user
      end
      return fail!(login, :sso_account_conflict) if user.nil?
      return fail!(login, :account_disabled) unless user.active
      return fail!(login, :sso_no_role) unless RoleAssignment.exists?(user: user)

      open_session(user, source: provider.protocol)
    end

    def self.group_dn(provider, group) = "#{provider.protocol}:#{group.to_s.strip.downcase}"

    private

    def new_identity?(provider, subject)
      !SsoIdentity.exists?(sso_provider: provider, subject_digest: SsoIdentity.digest(provider.identity_issuer, subject))
    end

    # Compte de cette identité ; créé au premier passage. nil si le login est déjà porté par un autre compte.
    def account_for(provider, subject, login, name:, email:)
      digest = SsoIdentity.digest(provider.identity_issuer, subject)
      identity = SsoIdentity.lock.find_by(sso_provider: provider, subject_digest: digest)
      profile = { name: name.to_s.strip.first(200).presence || login,
                  email: email.to_s.strip.downcase.then { |e| e.match?(URI::MailTo::EMAIL_REGEXP) ? e : nil } }
      if identity
        user = identity.user
        return nil if user.login != login && User.where.not(id: user.id).exists?(login: login)

        user.update!(login: login, **profile, last_synced_at: Time.current)
      else
        return nil if User.exists?(login: login)

        user = User.create!(login: login, source: "sso", active: true, last_synced_at: Time.current, **profile)
        identity = SsoIdentity.create!(sso_provider: provider, user: user, subject_digest: digest)
        Seuil::Audit.record("sso.account_created", actor: "sso", subject: user, after: { "provider" => provider.public_id, "protocol" => provider.protocol })
      end
      identity.update!(last_login_at: Time.current)
      user
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    # Groupes → rôles de L'ENTITÉ DU FOURNISSEUR (portée courante) ; attributions de groupe disparues retirées.
    def sync_roles(user, provider, groups)
      dns = Array(groups).grep(String).first(MAX_GROUPS).map { |group| self.class.group_dn(provider, group) }
      wanted = GroupRoleMapping.where(group_dn: dns).index_by(&:role_id)
      existing = RoleAssignment.where(user: user).index_by(&:role_id)
      wanted.each do |role_id, mapping|
        next if existing[role_id]

        RoleAssignment.create!(user: user, role_id: role_id, source: "sso_group", ad_group_dn: mapping.group_dn)
        Seuil::Audit.record("role.granted", actor: "sso", subject: user, after: { "role_id" => role_id, "group" => mapping.display_dn })
      end
      existing.each_value do |assignment|
        next unless RoleAssignment::GROUP_SOURCES.include?(assignment.source) && !dns.include?(assignment.ad_group_dn)

        assignment.destroy!
        Seuil::Audit.record("role.revoked", actor: "sso", subject: user, before: { "role_id" => assignment.role_id, "group" => assignment.ad_group_dn })
      end
    end
  end
end
