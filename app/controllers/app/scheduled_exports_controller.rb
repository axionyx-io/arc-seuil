# frozen_string_literal: true

module App
  # Exports programmés de l'administrateur des statistiques (STA-06) : les siens seulement (5 au plus), hebdomadaires ou
  # mensuels, d'un site de l'entité ou de toute l'entité ; création et suppression journalisées.
  class ScheduledExportsController < BaseController
    before_action { authorize current_tenant, :stats? }

    def index
      render json: { scheduled_exports: own.includes(:site).order(:created_at).map { |e| export_json(e) }, demo: Seuil::Demo.simulations_allowed? }
    end

    # « Envoyer maintenant » : instance de démonstration SEULEMENT (introuvable ailleurs) ; même envoi que le lundi,
    # marqué démonstration (ScheduledExportsJob.send_now!).
    def send_now
      raise ActiveRecord::RecordNotFound unless Seuil::Demo.simulations_allowed?

      export = own.find_by_public_id!(params[:id])
      return invalid if ScheduledExportsJob.send_now!(export).nil?

      render json: { scheduled_export: export_json(export.reload) }, status: :accepted
    end

    def create
      return invalid if own.count >= ScheduledExport::MAX_PER_USER

      attrs = params.expect(scheduled_export: %i[frequency site])
      site = attrs[:site].present? ? current_tenant.sites.find_by_public_id!(attrs[:site]) : nil
      export = ScheduledExport.create!(user: current_user, frequency: attrs[:frequency], site: site)
      Seuil::Audit.record("settings.changed", subject: current_tenant, after: { "scheduled_export" => export.public_id, "frequency" => export.frequency })
      render json: { scheduled_export: export_json(export) }, status: :created
    rescue ActiveRecord::RecordInvalid
      invalid
    end

    def destroy
      export = own.find_by_public_id!(params[:id])
      export.destroy!
      Seuil::Audit.record("settings.changed", subject: current_tenant, after: { "scheduled_export_removed" => export.public_id })
      head :no_content
    end

    private

    def own = ScheduledExport.where(user: current_user)

    def invalid
      render json: { error: "invalid", details: [ t("app.forms.invalid") ] }, status: :unprocessable_content
    end

    def export_json(export)
      { id: export.public_id, frequency: export.frequency, site: export.site&.name, last_run_at: export.last_run_at&.iso8601 }
    end
  end
end
