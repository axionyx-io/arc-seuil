# frozen_string_literal: true

# Compteur de crédit SMS d'un jour et d'une portée (« platform », owner_id 0 ; « tenant », owner_id = entité) : table
# technique sans donnée personnelle, écrite et lue par SmsCredits seul (anti-pompage, NOT-07) ; « demo_relay », owner_id 0 :
# relais réel des SMS de démonstration par e-mail (DemoSms, plafond SEUIL_DEMO_SMS_EMAIL_DAILY_MAX).
class SmsCredit < ApplicationRecord
  SCOPES = %w[platform tenant demo_relay].freeze

  validates :scope, inclusion: { in: SCOPES }
end
