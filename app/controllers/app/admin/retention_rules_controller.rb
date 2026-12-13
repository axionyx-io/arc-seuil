# frozen_string_literal: true

module App
  module Admin
    # Conservation des données de l'entité (ADM-12, RGPD-01) : une durée par type, dans des bornes ; aperçu de ce que
    # la prochaine purge fera (comptes seulement) ; purge immédiate sur demande (en job). Administrateur
    # (settings.manage) ; chaque changement est journalisé. Les signatures et le journal d'audit sont en ajout seul :
    # leur durée est affichée mais ils ne sont pas purgés (ADR-0025 non acceptée, Q-L3-10).
    class RetentionRulesController < BaseController
      # Au-delà, une purge demandée et jamais faite n'est plus « en cours » : l'écran dit qu'elle n'a pas abouti.
      PENDING_MAX = 10.minutes

      def index
        authorize current_tenant, :settings?
        RetentionRule.install_defaults!(current_tenant)
        rules = RetentionRule.order(:data_type).map do |rule|
          bounds = RetentionRule::BOUNDS.fetch(rule.data_type)
          { data_type: rule.data_type, days: rule.days, min: bounds.min, max: bounds.max,
            effect: RetentionRule::EFFECT.fetch(rule.data_type), last_purge_at: rule.last_purge_at }
        end
        render json: { rules: rules, preview: RetentionPurge.new.preview }.merge(purge_state)
      end

      def update
        authorize current_tenant, :settings?
        rule = RetentionRule.find_by!(data_type: params[:data_type].to_s)
        before = rule.days
        rule.update!(days: params.expect(retention_rule: [ :days ])[:days])
        Seuil::Audit.record("retention_rule.updated", subject: current_tenant,
                                                      before: { "data_type" => rule.data_type, "days" => before },
                                                      after: { "data_type" => rule.data_type, "days" => rule.days })
        head :no_content
      end

      def purge
        authorize current_tenant, :settings?
        RetentionPurgeJob.perform_later(current_tenant)
        Seuil::Audit.record("purge.executed", subject: current_tenant, after: { "requested" => true })
        render json: { queued: true }, status: :accepted
      end

      private

      # Retour de « Purger maintenant » (audit de recette du 17/11 : l'aperçu n'était pas rafraîchi) :
      # demande = purge.executed écrit par un compte (la passe, elle, est écrite par « retention » et pose
      # last_purge_at) ; demandée et pas encore passée = en cours ; trop ancienne sans passe = n'a pas abouti.
      def purge_state
        requested = AuditEvent.where(action: "purge.executed").where.not(actor_label: "retention").maximum(:occurred_at)
        done = RetentionRule.maximum(:last_purge_at)
        waiting = requested.present? && (done.nil? || done < requested)
        { purge_requested_at: requested&.iso8601, purge_pending: waiting && requested > PENDING_MAX.ago,
          purge_stalled: waiting && requested <= PENDING_MAX.ago }
      end
    end
  end
end
