# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
# Aucune donnée personnelle en clair dans les journaux (CDC §7.6, ADR-0017) : identifiants, secrets,
# et champs personnels des visiteurs et collaborateurs.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  :code, :first_name, :last_name, :name, :phone, :company, :purpose, :reason, :login, :data, :custom_fields, :answers, :signature, :file, /\Ahost\z/, /\Aq\z/
]
