# frozen_string_literal: true

# Alerte à l'administrateur d'une entité (INT-01, G5 de contrôle du PC1) : la synchronisation de l'annuaire s'est
# arrêtée sur le garde-fou des 20 % ; le compte d'un salarié parti reste actif tant qu'un administrateur autorisé
# n'a pas vérifié l'annuaire puis forcé la passe. Compteurs seulement : aucun nom, aucun login (NOT-04).
class AdminMailer < ApplicationMailer
  def directory_sync_aborted
    @tenant = params[:tenant]
    @deactivations = params[:deactivations].to_i
    @active = params[:active].to_i
    mail(subject: t(".subject"))
  end

  # Changement de la connexion unique de l'entité (INT-09, SsoChangeAlert) : nature, domaine éventuel, heure.
  def sso_changed
    @tenant = params[:tenant]
    @change = SsoChangeAlert::CHANGES.include?(params[:change]) ? params[:change] : "configured"
    @domain = params[:domain]
    @sole = params[:sole] == true
    zone = @tenant.sites.order(:id).first&.zone || ActiveSupport::TimeZone["Europe/Zurich"]
    @at = "#{I18n.l(Time.iso8601(params[:at]).in_time_zone(zone), format: :short)} (#{zone.name})"
    mail(subject: t(".subject"))
  end

  # Compte local de secours verrouillé (SECU-08, RescueLockAlert) : identifiant du compte et heure seulement.
  def rescue_locked
    @tenant = params[:tenant]
    @login = params[:login].to_s
    zone = @tenant.sites.order(:id).first&.zone || ActiveSupport::TimeZone["Europe/Zurich"]
    @at = "#{I18n.l(Time.iso8601(params[:at]).in_time_zone(zone), format: :short)} (#{zone.name})"
    mail(subject: t(".subject"))
  end

  # Compte de l'annuaire suspendu 15 minutes après 10 codes de double authentification faux (ADR-0029,
  # TwoFactorSuspensionAlert) : identifiant du compte, heure et durée seulement (ni adresse IP, ni code essayé).
  def two_factor_suspended
    @tenant = params[:tenant]
    @login = params[:login].to_s
    @minutes = params[:minutes].to_i
    zone = @tenant.sites.order(:id).first&.zone || ActiveSupport::TimeZone["Europe/Zurich"]
    @at = "#{I18n.l(Time.iso8601(params[:at]).in_time_zone(zone), format: :short)} (#{zone.name})"
    mail(subject: t(".subject"))
  end

  # Enrôlement de la double authentification d'un compte de l'annuaire, au titulaire du compte (relecture de sécurité du
  # 27/11, MEDIUM M1 : quiconque a le mot de passe pourrait enrôler son téléphone avant lui) : identifiant et heure
  # seulement ; ni secret, ni code, ni adresse IP.
  def two_factor_enrolled
    @tenant = params[:tenant]
    @login = params[:login].to_s
    zone = @tenant.sites.order(:id).first&.zone || ActiveSupport::TimeZone["Europe/Zurich"]
    @at = "#{I18n.l(Time.iso8601(params[:at]).in_time_zone(zone), format: :short)} (#{zone.name})"
    mail(subject: t(".subject"))
  end

  # Export programmé (STA-06) : lien signé vers l'export de la période (7 jours, 3 téléchargements, session du
  # destinataire exigée), JAMAIS le fichier en pièce jointe (NOT-04, SECU-09). Le lien est créé à la remise.
  def scheduled_export
    @export = params[:scheduled_export]
    @tenant = @export.tenant
    @from = params[:from].to_date
    @to = params[:to].to_date
    _link, token = ExportLink.issue!(@export, @from, @to)
    # Jeton en paramètre : filter_parameters (:token) le masque dans le journal Rails ; jamais dans le chemin (C12).
    @url = "#{root_url.chomp('/')}/app/export_links.csv?token=#{token}"
    @expires = I18n.l(ExportLink::TTL.from_now.to_date)
    @demo = params[:demo] == true # envoi anticipé de la démonstration, dit tel quel dans l'e-mail
    mail(subject: t(".subject", from: I18n.l(@from), to: I18n.l(@to)))
  end
end
