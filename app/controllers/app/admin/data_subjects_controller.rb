# frozen_string_literal: true

module App
  module Admin
    # Demandes des personnes (RGPD-04) dans l'entité courante, pour privacy.manage : retrouver un visiteur (égalité
    # stricte sur le nom, le nom complet ou l'entreprise, comme le carnet), exporter toutes ses données (JSON, ou le même
    # document en PDF lisible : SubjectExportPdf, ou l'archive complète avec ses documents déposés : SubjectExportZip), les
    # effacer en une opération (confirmation explicite). Recherche, export et effacement journalisés, sans nom.
    class DataSubjectsController < BaseController
      def index
        authorize current_tenant, :privacy?
        query = params[:q].to_s
        return render(json: { subjects: [] }) if query.strip.length < 2

        visitors = Visitor.search(query).order(:id).limit(20).to_a
        Seuil::Audit.record("subject.searched", subject: current_tenant, after: { "results" => visitors.size })
        render json: { subjects: visitors.map { |v| subject_json(v) } }
      end

      def export
        authorize current_tenant, :privacy?
        visitor = Visitor.find_by_public_id!(params[:id])
        subject = DataSubject.new(visitor)
        data = subject.export
        format = %w[pdf zip].include?(params[:format]) ? params[:format] : "json"
        documents = format == "zip" ? subject.documents : []
        after = { "visitor" => visitor.public_id, "visits" => data[:visits].size, "format" => format }
        after["documents"] = documents.size if format == "zip"
        Seuil::Audit.record("subject.exported", subject: current_tenant, after: after)
        response.headers["Cache-Control"] = "no-store"
        if format == "zip" # VIS-13 : archive en mémoire, aucun fichier en clair sur disque
          send_data SubjectExportZip.new(data, documents).render, filename: "donnees-#{visitor.public_id}.zip", type: "application/zip", disposition: "attachment"
        elsif format == "pdf"
          send_data SubjectExportPdf.new(data).render, filename: "donnees-#{visitor.public_id}.pdf", type: "application/pdf", disposition: "attachment"
        else
          send_data JSON.pretty_generate(data), filename: "donnees-#{visitor.public_id}.json", type: "application/json", disposition: "attachment"
        end
      end

      def destroy
        authorize current_tenant, :privacy?
        visitor = Visitor.find_by_public_id!(params[:id])
        return render(json: { error: "confirmation_required" }, status: :unprocessable_content) unless params[:confirm] == "erase"

        counts = DataSubject.new(visitor).erase!
        Seuil::Audit.record("subject.erased", subject: current_tenant, after: counts.merge("visitor" => visitor.public_id))
        render json: { erased: true, counts: counts }
      rescue DataSubject::DuringEvacuation
        render json: { error: "during_evacuation", details: [ t("app.admin.subject_during_evacuation") ] }, status: :unprocessable_content
      end

      private

      def subject_json(visitor)
        { public_id: visitor.public_id, name: visitor.full_name, company: visitor.company,
          visits: visitor.visit_visitors.count, last_visit: visitor.visits.maximum(:scheduled_at)&.iso8601 }
      end
    end
  end
end
