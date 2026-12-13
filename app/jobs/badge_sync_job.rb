# frozen_string_literal: true

# Appel au contrôle d'accès pour un badge (émission ou retrait, REC-05/06, INT-02), sous la portée de son entité ;
# les échecs sont repris par BadgeLifecycle.failed! (relance différée), jamais perdus.
class BadgeSyncJob < ApplicationJob
  queue_as :default

  def perform(badge)
    BadgeLifecycle.sync!(badge)
  end
end
