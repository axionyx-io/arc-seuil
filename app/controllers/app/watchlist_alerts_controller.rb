# frozen_string_literal: true

module App
  # Alertes de la liste de surveillance (SEC-02) : correspondances relevées à la pré-annonce ou à l'arrivée, pour
  # watchlist.manage seulement (404 neutre sinon). Chaque lecture et chaque décision est journalisée sans nom (SEC-03).
  # « Lever » (fausse alerte) libère le badge automatique retenu pour une personne interdite (Q-L3-2) ; « confirmer »
  # garde la retenue : la suite (accompagnement, refus d'accès) relève de la sécurité sur place.
  class WatchlistAlertsController < BaseController
    RECENT = 90.days

    before_action :require_watchlist!
    after_action :verify_policy_scoped, only: :index

    def index
      authorize WatchlistAlert
      return render(json: summary_json) if params[:summary].present?

      alerts = policy_scope(WatchlistAlert).where(created_at: RECENT.ago..).or(policy_scope(WatchlistAlert).open)
                                           .includes(:watchlist_entry, :visitor, :handled_by, visit: %i[host_user site], check_in: [])
                                           .order(Arel.sql("state = 'open' DESC"), created_at: :desc).limit(200).to_a
      Seuil::Audit.record("watchlist_alert.read", subject: current_tenant, after: { "scope" => "list", "count" => alerts.size })
      render json: { alerts: alerts.map { |a| alert_json(a) }, open: alerts.count { |a| a.state == "open" } }
    end

    def show
      alert = find_alert
      authorize alert
      Seuil::Audit.record("watchlist_alert.read", subject: current_tenant, after: { "scope" => "alert", "alert" => alert.public_id })
      render json: { alert: alert_json(alert) }
    end

    def clear = decide("cleared")
    def confirm = decide("confirmed")

    private

    # Résumé sans aucune donnée personnelle (nombre d'alertes ouvertes, dernière alerte) : sert au rafraîchissement
    # temps réel et à l'interrogation de repli, donc non journalisé ; la liste nominative, elle, l'est à chaque lecture.
    def summary_json
      scope = policy_scope(WatchlistAlert)
      { open: scope.open.count, latest: scope.maximum(:updated_at)&.iso8601(6) }
    end

    def decide(state)
      alert = find_alert
      authorize alert, :update?
      # Deux décisions simultanées (G5 PC1, LOW) : la seconde voit l'état écrit par la première.
      decided = alert.with_lock do
        next false unless alert.state == "open"

        alert.update!(state: state, handled_by: current_user, handled_at: Time.current)
      end
      return render(json: { error: "already_handled" }, status: :conflict) unless decided

      Seuil::Audit.record("watchlist_alert.#{state}", subject: current_tenant, after: { "alert" => alert.public_id, "kind" => alert.entry_kind })
      release_badge(alert) if state == "cleared"
      WatchlistChannel.changed!(current_tenant)
      render json: { alert: alert_json(alert) }
    end

    # Fausse alerte levée : le badge automatique et l'accès Wi-Fi retenus à l'arrivée sont demandés, si la personne est encore sur site et
    # qu'aucune autre alerte « interdite » ne reste ouverte pour ce passage.
    def release_badge(alert)
      check_in = alert.check_in
      return if check_in.nil? || check_in.left_at || WatchlistAlert.open.where(check_in: check_in, entry_kind: "banned").exists?

      ArrivalRecorder.isolated(check_in, "badge.failed", "operation" => "issue") { BadgeLifecycle.auto_issue!(check_in) }
      ArrivalRecorder.isolated(check_in, "wifi.failed") { GuestWifi.after_arrival!(check_in) } # retenu aussi (audit neutre 26/11)
    end

    def require_watchlist!
      raise ActiveRecord::RecordNotFound unless pundit_user.can?(Seuil::Permissions::WATCHLIST_MANAGE)
    end

    def find_alert
      policy_scope(WatchlistAlert).find_by_public_id!(params[:id])
    end

    def alert_json(alert)
      entry = alert.watchlist_entry
      visit = alert.visit
      zone = visit&.site&.zone || Time.zone
      { public_id: alert.public_id, state: alert.state, trigger: alert.trigger, match: alert.match_kind, score: alert.score.to_f,
        kind: alert.entry_kind, created_at: alert.created_at.iso8601,
        entry: entry && { public_id: entry.public_id, name: [ entry.first_name, entry.last_name ].compact.join(" "), company: entry.company,
                          reason: entry.reason },
        # SEC-04 : correspondance sur la liste partagée d'une autre entité du site : son nom seulement, jamais l'entrée.
        shared_from: alert.shared_source_name,
        visitor: alert.visitor && { name: alert.visitor.full_name, company: alert.visitor.company },
        # Point 2 de la fiche V2 (B2) : correspondance sur la fiche du contact ou sur ce qui a été déclaré à la borne
        # (entreprise de CE passage, qui peut différer de la fiche).
        matched_on: alert.matched_on, declared_company: alert.check_in&.declared_company,
        visit: visit && { site: visit.site.name, host: visit.host_user&.name, scheduled_at: visit.scheduled_at.in_time_zone(zone).iso8601,
                          time_zone: visit.site.time_zone },
        arrived_at: alert.check_in&.arrived_at&.in_time_zone(zone)&.iso8601, left_at: alert.check_in&.left_at&.in_time_zone(zone)&.iso8601,
        handled_by: alert.handled_by&.name, handled_at: alert.handled_at&.iso8601 }
    end
  end
end
