# frozen_string_literal: true

# Plafonds anti-fraude des SMS (pompage, IRSF ; revue sécurité et G5 du 13/11) : crédit RÉSERVÉ avant la mise en file,
# de façon atomique, sur deux portées : l'entité (Notifier::DAILY_SMS_MAX, sauf l'alerte d'évacuation) et toute la
# plateforme (SMS_PLATFORM_DAILY_MAX, évacuation comprise). Réserver = s'assurer que la ligne du jour existe
# (INSERT … ON DUPLICATE KEY), puis UPDATE … SET used = used + 1 WHERE used < plafond : une seule ligne touchée ou
# aucune, sans lecture préalable ; deux envois simultanés au bord du plafond n'en font passer qu'un. Un crédit pris sur
# l'entité est rendu si la plateforme refuse ; les deux sont rendus si l'envoi échoue définitivement avant la passerelle
# (SmsDeliveryJob). Le jour est celui du serveur (Time.current).
module SmsCredits
  Refused = Class.new(StandardError) do
    attr_reader :scope

    def initialize(scope)
      @scope = scope
      super("plafond SMS atteint (#{scope})")
    end
  end

  module_function

  def platform_limit = Seuil.config.dig(:sms_gateway, :platform_daily_max).to_i
  def tenant_limit = Notifier::DAILY_SMS_MAX

  # Réserve un crédit ; tenant nil = plateforme seule (alerte d'évacuation). Lève Refused(:tenant | :platform).
  def reserve!(tenant:, day: Time.current.to_date)
    if tenant
      raise Refused, :tenant unless take(:tenant, tenant.id, tenant_limit, day)
    end
    return true if take(:platform, 0, platform_limit, day)

    give_back(:tenant, tenant.id, day) if tenant
    raise Refused, :platform
  end

  def release!(tenant:, day:)
    give_back(:tenant, tenant.id, day) if tenant
    give_back(:platform, 0, day)
  end

  # Lecture indicative (annonce au kiosque, choix du canal) ; seule la réservation fait foi.
  def available?(tenant:, day: Time.current.to_date)
    (tenant.nil? || used(:tenant, tenant.id, day) < tenant_limit) && used(:platform, 0, day) < platform_limit
  end

  def used(scope, owner_id, day)
    SmsCredit.where(scope: scope.to_s, owner_id: owner_id, day: day).pick(:used).to_i
  end

  def take(scope, owner_id, limit, day)
    return false if limit <= 0

    now = Time.current
    SmsCredit.insert_all([ { scope: scope.to_s, owner_id: owner_id, day: day, used: 0, created_at: now, updated_at: now } ]) # rubocop:disable Rails/SkipsModelValidations
    SmsCredit.where(scope: scope.to_s, owner_id: owner_id, day: day).where(used: ...limit)
             .update_all([ "used = used + 1, updated_at = ?", now ]) == 1 # rubocop:disable Rails/SkipsModelValidations
  end

  def give_back(scope, owner_id, day)
    SmsCredit.where(scope: scope.to_s, owner_id: owner_id, day: day).where("used > 0")
             .update_all([ "used = used - 1, updated_at = ?", Time.current ]) # rubocop:disable Rails/SkipsModelValidations
  end
end
