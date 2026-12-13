# frozen_string_literal: true

module App
  # Téléchargement d'un export programmé (STA-06) par son lien signé : seulement à la session de son destinataire, qui
  # garde stats.read dans l'entité ; 7 jours et 3 téléchargements au plus ; sinon « introuvable » (410 si le lien a
  # simplement expiré ou servi) ; chaque téléchargement journalisé.
  class ExportLinksController < BaseController
    def show
      authorize current_tenant, :stats?
      link = ExportLink.includes(scheduled_export: :site).find_by(token_digest: ExportLink.digest(params[:token].to_s))
      raise ActiveRecord::RecordNotFound if link.nil? || link.scheduled_export.user_id != current_user.id
      return head(:gone) unless link.consume!

      export = link.scheduled_export
      cells, csv = StatisticsExport.csv(link.period_from, link.period_to, sites: export.site ? [ export.site ] : current_tenant.sites.to_a)
      Seuil::Audit.record("export.created", subject: current_tenant, after: { "type" => "statistics", "format" => "csv", "rows" => cells.size,
                                                                            "scheduled_link" => true })
      response.headers["Cache-Control"] = "no-store"
      send_data csv, filename: "statistiques-#{link.period_from.iso8601}-#{link.period_to.iso8601}.csv", type: "text/csv; charset=utf-8",
                     disposition: "attachment"
    end
  end
end
