# frozen_string_literal: true

module App
  # Liste de surveillance de l'entité (SEC-01, SEC-03) : personnes interdites et VIP, pour watchlist.manage seulement
  # (administrateur et sécurité, CDC §4.1). Tout autre rôle reçoit un 404 neutre : l'existence même de la liste ne se
  # devine pas. Chaque lecture (liste, fiche) et chaque modification est journalisée, sans aucun nom (identifiant public
  # et type seulement). Aucun export de masse. Revue annuelle : une entrée non revue depuis la durée de la règle
  # « watchlist » (365 jours par défaut, ADM-12) est signalée « à revoir ».
  class WatchlistEntriesController < BaseController
    before_action :require_watchlist!
    after_action :verify_policy_scoped, only: :index

    def index
      authorize WatchlistEntry
      entries = policy_scope(WatchlistEntry).order(:created_at).to_a
      Seuil::Audit.record("watchlist.viewed", subject: current_tenant, after: { "scope" => "list", "count" => entries.size })
      render json: { entries: entries.map { |e| entry_json(e) }, due: entries.count { |e| due?(e) }, kinds: WatchlistEntry::KINDS }
    end

    def show
      entry = find_entry
      authorize entry
      Seuil::Audit.record("watchlist.viewed", subject: current_tenant, after: { "scope" => "entry", "entry" => entry.public_id })
      render json: { entry: entry_json(entry) }
    end

    def create
      authorize WatchlistEntry
      entry = WatchlistEntry.create!(entry_params.merge(reviewed_at: Time.current))
      Seuil::Audit.record("watchlist.created", subject: current_tenant, after: { "entry" => entry.public_id, "kind" => entry.kind })
      render json: { entry: entry_json(entry) }, status: :created
    end

    def update
      entry = find_entry
      authorize entry
      entry.update!(entry_params)
      fields = entry.saved_changes.keys - %w[updated_at name_normalized]
      Seuil::Audit.record("watchlist.updated", subject: current_tenant, after: { "entry" => entry.public_id, "kind" => entry.kind, "fields" => fields })
      render json: { entry: entry_json(entry) }
    end

    def destroy
      entry = find_entry
      authorize entry
      entry.destroy!
      Seuil::Audit.record("watchlist.deleted", subject: current_tenant, before: { "entry" => entry.public_id, "kind" => entry.kind })
      head :no_content
    end

    # Revue annuelle (RGPD-01) : l'entrée est confirmée telle quelle ; sinon elle se modifie ou se supprime.
    def review
      entry = find_entry
      authorize entry, :update?
      entry.update!(reviewed_at: Time.current)
      Seuil::Audit.record("watchlist.reviewed", subject: current_tenant, after: { "entry" => entry.public_id })
      render json: { entry: entry_json(entry) }
    end

    private

    def require_watchlist!
      raise ActiveRecord::RecordNotFound unless pundit_user.can?(Seuil::Permissions::WATCHLIST_MANAGE)
    end

    def find_entry
      policy_scope(WatchlistEntry).find_by_public_id!(params[:id])
    end

    def entry_params
      params.expect(watchlist_entry: %i[first_name last_name company kind reason])
    end

    def review_after
      @review_after ||= (RetentionRule.find_by(data_type: "watchlist")&.days || RetentionRule::DEFAULTS["watchlist"]).days
    end

    def due?(entry)
      (entry.reviewed_at || entry.created_at) < review_after.ago
    end

    def entry_json(entry)
      { public_id: entry.public_id, first_name: entry.first_name, last_name: entry.last_name, company: entry.company,
        kind: entry.kind, reason: entry.reason, reviewed_at: entry.reviewed_at, created_at: entry.created_at, due: due?(entry) }
    end
  end
end
