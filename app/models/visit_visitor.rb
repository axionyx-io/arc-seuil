# frozen_string_literal: true

# Participation d'un visiteur à une visite (visite de groupe, VIS-07).
class VisitVisitor < ApplicationRecord
  include TenantScoped
  include HasPublicId

  STATUSES = %w[expected arrived left cancelled no_show].freeze

  belongs_to :visit
  belongs_to :visitor
  has_many :documents, class_name: "VisitorDocument", dependent: :destroy

  # Réponses au questionnaire de pré-visite (VIS-13), chiffrées en JSON.
  encrypts :questionnaire_data
  # Numéro de l'accord SMS donné par le lien de CETTE visite (NOT-07) ; sinon celui du profil.
  encrypts :sms_phone

  # Accord SMS lu AU MOMENT DE L'ENVOI, jamais recopié dans une visite : accord de
  # CETTE participation (lien « Choisir les SMS » : rappel et Wi-Fi), ou accord durable du contact (case « rappels de mes
  # prochaines visites » de la borne, Visitor#sms_consent_at), pour le rappel de la veille et les exercices.
  def sms_reminders_consent? = sms_opt_in || visitor&.sms_consent_at.present?

  # SMS Wi-Fi de cette visite : accord de la participation, ou case « Recevoir l'accès Wi-Fi par SMS » de la borne
  # (sms_wifi_consent : cette visite seulement).
  def sms_wifi_consent? = sms_opt_in || sms_wifi_consent

  def sms_number = sms_phone.presence || visitor&.phone

  # Langue des envois à ce visiteur pour cette visite (ADM-13) : invitation, rappel, modification, annulation, lien, SMS,
  # Wi-Fi. Celle de la participation, sinon celle de la visite, sinon celle de l'entité.
  def visitor_locale
    self.class.supported_locale(locale) || self.class.supported_locale(visit&.invitation_locale) || tenant.default_locale
  end

  def self.supported_locale(value)
    Tenant::SUPPORTED_LOCALES.include?(value.to_s) ? value.to_s : nil
  end

  def questionnaire_answers
    parsed = questionnaire_data.present? ? JSON.parse(questionnaire_data) : {}
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end

  validates :visitor_id, uniqueness: { scope: :visit_id }
  validates :status, inclusion: { in: STATUSES }
  validates :locale, inclusion: { in: Tenant::SUPPORTED_LOCALES }, allow_nil: true
end
