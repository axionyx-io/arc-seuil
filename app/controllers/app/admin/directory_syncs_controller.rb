# frozen_string_literal: true

module App
  module Admin
    # Synchronisation de l'annuaire (INT-01) : état de la dernière passe et passe à la demande (une par 5 min et par
    # entité). « Forcer » lève le garde-fou des 20 % seulement sur les entités que le demandeur administre (ou toutes,
    # pour un administrateur de la plateforme) : la portée est vérifiée ici et revérifiée au moment de la passe.
    class DirectorySyncsController < BaseController
      THROTTLE = 5.minutes
      # Au-delà, une passe demandée et jamais faite n'est plus « en cours » : l'écran dit qu'elle n'a pas abouti.
      PENDING_MAX = 10.minutes

      def show
        authorize current_tenant, :directory_sync?
        last = CrossTenant::DirectorySync.last_run
        requested = CrossTenant::DirectorySync.last_request_at(current_tenant)
        # Retour visible de « Synchroniser maintenant » (audit de recette du 17/11) : demandée et pas
        # encore passée = en cours ; trop ancienne sans passe = n'a pas abouti (file des tâches, sonde /up/jobs).
        waiting = requested.present? && (last.nil? || last[:occurred_at] < requested)
        render json: { last_run: last, throttle_seconds: THROTTLE.to_i, can_force: can_force?(last), requested_at: requested&.iso8601,
                       pending: waiting && requested > PENDING_MAX.ago, stalled: waiting && requested <= PENDING_MAX.ago }
      end

      def create
        authorize current_tenant, :directory_sync?
        if CrossTenant::DirectorySync.requested_since?(THROTTLE.ago, tenant: current_tenant)
          return render(json: { error: "throttled" }, status: :too_many_requests)
        end

        force = ActiveModel::Type::Boolean.new.cast(params[:force]) || false
        return render(json: { error: "forbidden_scope" }, status: :forbidden) if force && !can_force?(CrossTenant::DirectorySync.last_run)

        # Chaîne de l'entité demandeuse : la limite d'une demande par 5 min y est relue.
        Seuil::Audit.record("directory.sync_requested", after: { "forced" => force })
        DirectorySyncJob.perform_later(requested_by: current_user, force: force, authorized_tenant_ids: authorized_scope)
        render json: { queued: true, forced: force }, status: :accepted
      end

      private

      # Entités où l'utilisateur a roles.manage, ou "all" pour un administrateur de la plateforme.
      def authorized_scope
        return "all" if CrossTenant::DirectorySync.platform_admin?(current_user)

        CrossTenant::Authentication.tenants_for(current_user)
                                   .select { |tenant| AuthContext.new(current_user, tenant).can?(Seuil::Permissions::ROLES_MANAGE) }.map(&:id)
      end

      # Forcer n'a de sens qu'après un arrêt du garde-fou, et seulement si l'utilisateur couvre les entités touchées.
      def can_force?(last)
        return false unless last && last[:action] == "directory.sync_aborted" && %w[guard force_scope].include?(last[:data]["reason"])

        scope = authorized_scope
        return true if scope == "all"

        affected = Tenant.where(public_id: Array(last[:data]["affected_tenants"])).pluck(:id)
        (affected - scope).empty?
      end
    end
  end
end
