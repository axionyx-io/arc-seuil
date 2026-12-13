# frozen_string_literal: true

module App
  # Badge d'un passage depuis le poste d'accueil (REC-05, REC-06), badges.manage (admin, réception) : émission
  # manuelle (profil du type, sinon profil du bâtiment ; relance d'une émission en échec) et désactivation. Le
  # contrôle d'accès n'est jamais appelé dans la requête : BadgeSyncJob s'en charge (file de reprise).
  class BadgesController < BaseController
    def create
      check_in = find_check_in
      authorize check_in, :badge?
      badge = BadgeLifecycle.issue!(check_in, profile: params[:access_profile].to_s.presence)
      render json: { badge: badge_json(badge) }, status: :accepted
    rescue ArgumentError => e
      render json: { error: "invalid", details: [ t("app.badges.#{error_key(e)}") ] }, status: :unprocessable_content
    end

    def destroy
      check_in = find_check_in
      authorize check_in, :badge?
      badge = Badge.where(check_in: check_in).order(:id).last
      raise ActiveRecord::RecordNotFound if badge.nil?

      render json: { badge: badge_json(BadgeLifecycle.request_revoke!(badge, reason: "manual")) }, status: :accepted
    end

    private

    def find_check_in
      CheckIn.find_by_public_id!(params[:check_in_id])
    end

    def error_key(error)
      { "mode badge" => "mode", "passage terminé" => "left", "aucun profil d'accès" => "no_profile", "badge déjà émis" => "already",
        "profil non autorisé" => "profile_not_allowed", "validité échue" => "expired" }.fetch(error.message, "invalid")
    end

    def badge_json(badge)
      { state: badge.sync_state, simulated: badge.simulated?, profile: badge.access_profile, valid_until: badge.valid_until }
    end
  end
end
