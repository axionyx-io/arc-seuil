# frozen_string_literal: true

# Toutes les 5 minutes (REC-06) : retire les badges dont l'échéance est passée et relance ceux dont la reprise est due
# ou non datée (filet si une mise en file s'est perdue) ; un retrait n'est jamais laissé sans relance. Job de maintenance sans entité ; chaque entité sous sa propre portée.
class BadgeExpiryJob < ApplicationJob
  tenant_optional!
  queue_as :default

  # Toutes les entités, désactivées comprises : le badge d'un visiteur d'une entité désactivée doit être retiré aussi.
  def perform(now: Time.current)
    Tenant.find_each do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        just_requested = []
        Badge.where(sync_state: %w[issued failed pending], revoke_requested_at: nil).where(valid_until: ..now).find_each do |badge|
          BadgeLifecycle.request_revoke!(badge, reason: "expired")
          just_requested << badge.id # déjà mis en file : pas de doublon ci-dessous
        end
        # Filet : reprises dues, et toute opération sans date de reprise (mise en file perdue, données anciennes) ; une
        # émission en échec abandonnée après 24 h (failed, sans date, alertée) n'est pas relancée d'office.
        Badge.to_sync.where(next_attempt_at: ..now)
             .or(Badge.to_sync.where(next_attempt_at: nil).where.not(sync_state: "failed"))
             .where.not(id: just_requested)
             .find_each { |badge| BadgeSyncJob.perform_later(badge) }
      end
    end
  end
end
