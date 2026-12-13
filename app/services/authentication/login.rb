# frozen_string_literal: true

module Authentication
  # Connexion au back-office (SECU-03) :
  #   1. compte local de secours (source = local) : mot de passe bcrypt puis TOTP obligatoire ; verrouillé après
  #      User::LOCK_AFTER échecs consécutifs (RescueLockout), réponse identique à celle d'un mot de passe ou d'un code faux ;
  #   2. sinon annuaire (adaptateur Directory) : bind LDAP, mise à jour du profil et des rôles ; si une entité du compte
  #      exige la double authentification (2FA tous comptes, ajout Axionyx 27/11), code TOTP ou enrôlement imposé avant
  #      toute session, avec le même verrouillage que le compte de secours (échecs du second facteur seulement).
  # Chaque tentative est journalisée dans la chaîne d'audit globale.
  class Login
    include Outcomes

    # Identifiant accepté avant tout appel (revue sécurité 2a6bf76) : 1 à 128 caractères d'identifiant (lettres, chiffres,
    # . _ - @ et l'apostrophe des noms). Sinon refus « identifiants invalides » sans interroger l'annuaire ni la base.
    LOGIN_FORMAT = /\A[\p{L}\p{N}._@'-]{1,128}\z/

    def initialize(directory: Seuil::Adapters.for(:directory), ip: nil, user_agent: nil)
      @directory = directory
      @ip = ip
      @user_agent = user_agent
    end

    def call(login:, password:)
      login = login.to_s.strip.downcase
      return fail!(login.first(TenantDirectory::MAX_LOGIN), :invalid_credentials) if !login.match?(LOGIN_FORMAT) || password.blank?

      local = User.find_by(login: login, source: "local")
      return authenticate_local(local, password) if local

      authenticate_directory(login, password)
    end

    # Deuxième étape : code TOTP ou code de secours (compte local, ou de l'annuaire sous double authentification).
    # Contrôle de suspension, jugement du code et décompte de l'échec sous LE MÊME verrou de ligne
    # (L3 du 27/11) : des saisies simultanées depuis plusieurs adresses ne font jamais juger plus de codes qu'il
    # n'en reste avant la suspension. L'alerte de suspension part après le verrou.
    def verify_otp(user, code)
      return fail!(user.login, :invalid_otp) unless user.local? || user.two_factor_required?

      outcome = user.with_lock do
        next :locked if user.locked?
        next :ok if Totp.verify(user, code)

        user.register_failed_login! ? :newly_locked : :failed
      end
      return failed_second_factor!(user, outcome) unless outcome == :ok

      user.reset_failed_logins!
      open_session(user)
    end

    # Enrôlement imposé d'un compte de l'annuaire (secret en attente, gardé dans l'état intermédiaire chiffré) : le code
    # saisi doit correspondre ; alors seulement le secret et les codes de secours sont enregistrés et la session ouverte.
    # Retourne [résultat, codes de secours en clair ou nil]. Un compte déjà enrôlé entre-temps n'est jamais réécrit.
    def confirm_enrollment(user, secret, code)
      return [ fail!(user.login, :invalid_otp), nil ] unless user.two_factor_required?

      # Suspension relue sous le verrou, échec compté sous le même verrou.
      codes = user.with_lock do
        next :locked if user.locked?
        next :already if user.otp_enabled?

        timestamp = Totp.verify_pending(secret, code)
        next(user.register_failed_login! ? :newly_locked : :failed) if timestamp.nil?

        Totp.enroll!(user, secret).tap { user.update_column(:otp_last_used_at, Time.zone.at(timestamp)) } # rubocop:disable Rails/SkipsModelValidations
      end
      return [ fail!(user.login, :invalid_otp), nil ] if codes == :already
      return [ failed_second_factor!(user, codes), nil ] if codes.is_a?(Symbol)

      Seuil::Audit.record("two_factor.enrolled", actor: user, tenant: nil, subject: user, ip: @ip, user_agent: @user_agent)
      TwoFactorEnrolledNotice.deliver(user)
      user.reset_failed_logins!
      [ open_session(user), codes ]
    end

    private

    def authenticate_local(user, password)
      return fail!(user.login, :account_disabled) unless user.active

      # Verrou relu et échec compté sous le même verrou de ligne.
      outcome = user.with_lock do
        valid = user.authenticate(password) # toujours évalué : même coût, verrouillé ou non
        next :locked if user.locked?
        next :valid if valid

        user.register_failed_login! ? :newly_locked : :failed
      end
      return fail!(user.login, :account_locked, shown: :invalid_credentials) if outcome == :locked

      unless outcome == :valid
        RescueLockout.locked!(user, ip: @ip) if outcome == :newly_locked
        return fail!(user.login, :invalid_credentials)
      end
      return fail!(user.login, :otp_not_enabled) unless user.otp_enabled?

      Authentication::Result.otp_required(user)
    end

    # Second facteur refusé : code faux → « code invalide ». Compte de l'annuaire suspendu (le code qui déclenche la
    # suspension et tout code suivant ; point 5, G3 d'Axionyx du 28/11) → « suspendue jusqu'à HH:MM » : la personne a
    # déjà prouvé son mot de passe, rien n'est révélé à un tiers. Compte local de secours : verrou durable, inchangé
    # (« code invalide »). Alerte de suspension posée sous le verrou, envoyée ici, hors de lui.
    def failed_second_factor!(user, outcome)
      RescueLockout.locked!(user, ip: @ip) if outcome == :newly_locked
      return fail!(user.login, :invalid_otp) unless %i[locked newly_locked].include?(outcome)
      return fail!(user.login, :account_locked, shown: :invalid_otp) if user.local?

      fail!(user.login, :account_locked, shown: :two_factor_suspended, user: user)
    end

    # Annuaire en panne (résilience) : coupe-circuit propre à CET annuaire (la connexion précède le choix de l'entité, la
    # clé est donc celle de l'annuaire, distincte de celles de la recherche d'hôte). Seules les pannes d'infrastructure
    # comptent, au seuil de 3 en 30 s ; circuit ouvert, la réponse « annuaire indisponible, utilisez le compte de
    # secours » est immédiate. Le compte de secours, vérifié avant, n'est jamais concerné.
    def authenticate_directory(login, password)
      person = Seuil::CircuitBreaker.call("#{@directory.circuit_key}:login", errors: [ Seuil::Adapters::Directory::Base::Unavailable ],
                                                                             trip_on: [ Seuil::Adapters::Directory::Base::Unreachable ]) do
        @directory.authenticate(login, password)
      end
      return fail!(login, :invalid_credentials) if person.nil?

      user = DirectorySync.new.upsert(person)
      return fail!(login, :account_disabled) unless user.active
      return open_session(user) unless user.two_factor_required?
      # Verrouillé par des échecs du second facteur : même réponse qu'un mot de passe faux (pas d'énumération).
      # Suspendu par des échecs du second facteur : le mot de passe est JUSTE (vérifié par l'annuaire juste avant), la
      # suspension est donc dite (heure de fin) ; un mot de passe faux, lui, reçoit toujours la réponse générique.
      return fail!(login, :account_locked, shown: :two_factor_suspended, user: user) if user.locked?

      user.otp_enabled? ? Authentication::Result.otp_required(user) : Authentication::Result.enrollment_required(user)
    rescue Seuil::Adapters::Directory::Base::AccountDisabled
      fail!(login, :account_disabled)
    rescue DirectorySync::LoginTaken
      fail!(login, :sso_account_conflict)
    rescue Seuil::Adapters::Directory::Base::Unavailable
      fail!(login, :directory_unavailable)
    end
  end
end
