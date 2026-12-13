# frozen_string_literal: true

module Authentication
  # Résultat d'une tentative de connexion.
  #   success → user + session + token de cookie
  #   otp_required → compte local, ou de l'annuaire sous double authentification : mot de passe accepté, code TOTP attendu
  #   enrollment_required → compte de l'annuaire sous double authentification, pas encore enrôlé : enrôlement imposé
  #   failure → :invalid_credentials | :account_disabled | :directory_unavailable | :invalid_otp
  Result = Data.define(:status, :user, :session, :token, :reason) do
    def self.success(user, session, token) = new(status: :success, user: user, session: session, token: token, reason: nil)
    def self.otp_required(user) = new(status: :otp_required, user: user, session: nil, token: nil, reason: nil)
    def self.enrollment_required(user) = new(status: :enrollment_required, user: user, session: nil, token: nil, reason: nil)
    # `user` : seulement pour une suspension dite à l'écran (two_factor_suspended, heure de fin), jamais pour un échec qui
    # doit rester muet sur l'existence du compte.
    def self.failure(reason, user: nil) = new(status: :failure, user: user, session: nil, token: nil, reason: reason)

    def success? = status == :success
    def otp_required? = status == :otp_required
    def enrollment_required? = status == :enrollment_required
    def failure? = status == :failure
  end
end
