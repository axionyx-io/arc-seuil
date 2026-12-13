# frozen_string_literal: true

# Notification sortante (e-mail, SMS, Teams, webhook) et son statut d'envoi (NOT-*, INT-03).
class Notification < ApplicationRecord
  include TenantScoped

  CHANNELS = %w[email sms teams webhook].freeze
  # « delivered » : remise confirmée par la passerelle SMS (suivi de remise, INT-12).
  # « replaced » : invitation remplacée par une réémise (recalage du jeu de démonstration, DemoDateShift) ; jamais envoyée.
  STATUSES = %w[queued sending sent delivered failed bounced replaced].freeze

  encrypts :recipient
  # Copie (Cc) d'un e-mail (V2 point 11) : liste d'adresses, chiffrée ; jamais journalisée.
  serialize :cc, coder: JSON
  encrypts :cc

  def cc_addresses = Array(cc).compact_blank
  # Démonstration seulement (Sms::DemoEmail, DemoSms ; ADR-0028, addendum du 27/11) : texte du SMS remis par e-mail, pour
  # l'aperçu de « Envois », et adresse de la personne (relais réel) ; pour un e-mail de démonstration, l'e-mail tel que
  # reçu (DemoMail, JSON objet/texte/pièces jointes) ; jamais rempli hors démonstration.
  encrypts :demo_body, :demo_email

  belongs_to :visit, optional: true

  validates :channel, inclusion: { in: CHANNELS }
  validates :status, inclusion: { in: STATUSES }
  validates :template, presence: true
  validates :locale, inclusion: { in: I18n.available_locales.map(&:to_s) }
end
