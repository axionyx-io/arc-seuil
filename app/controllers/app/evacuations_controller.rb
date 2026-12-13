# frozen_string_literal: true

module App
  # Évacuation d'un site (URG-02, URG-04) : déclenchement (réelle ou exercice, une seule ouverte par site toutes
  # entités confondues) et fin explicite, par evacuation.manage dans une entité qui dessert le site. Aucun appel
  # automatique à un système extérieur (contrôle d'accès, messagerie, SMS) : le SMS aux présents (URG-07) part sur le
  # seul geste de la sécurité, et jamais pendant un exercice sans choix explicite.
  class EvacuationsController < BaseController
    def create
      authorize Evacuation, :create?
      site = current_tenant.sites.find_by_public_id!(params.expect(:site))
      drill = ActiveModel::Type::Boolean.new.cast(params[:drill]) == true
      evacuation, created = CrossTenant::Emergency.start!(site, pundit_user, drill: drill)
      unless created
        return render(json: { error: "already_ongoing", evacuation: CrossTenant::Emergency.status(evacuation).to_h }, status: :conflict)
      end

      Seuil::Audit.record("evacuation.started", subject: site, after: { "drill" => drill, "evacuation" => evacuation.public_id })
      render json: { evacuation: CrossTenant::Emergency.status(evacuation).to_h }, status: :created
    end

    # Rapport post-évacuation (URG-06) : durée, présents, en sécurité, sortis, non pointés, points de rassemblement ; en
    # PDF, la liste nominative des non pointés de l'entité (les autres entités du site : leur nombre). Journalisé.
    def report
      evacuation = CrossTenant::Emergency.find_ended(params[:id], pundit_user) or raise ActiveRecord::RecordNotFound
      authorize evacuation, :show?
      report = evacuation.report.to_h
      missing = CrossTenant::Emergency.missing_rows(evacuation, pundit_user)
      Seuil::Audit.record("export.created", subject: evacuation.site,
                                            after: { "type" => "evacuation_report", "format" => request.format.symbol.to_s, "rows" => missing.size })
      # Les compteurs portent sur tout le site : lecture inter-entités journalisée dès qu'une autre entité le dessert
      # (revue sécurité 691d090, LOW ; règle 4), sans nom.
      tenants = evacuation.site.site_tenants.pluck(:tenant_id).sort
      Seuil::Audit.record("cross_tenant.read", subject: evacuation.site, after: { "tenants" => tenants, "scope" => "evacuation_report" }) if tenants.size > 1
      response.headers["Cache-Control"] = "no-store"
      respond_to do |format|
        format.json { render json: { report: report_json(evacuation, report, missing) } }
        format.pdf { send_data report_pdf(evacuation, report, missing), filename: "rapport-evacuation.pdf", type: "application/pdf", disposition: "inline" }
      end
    end

    # SMS d'évacuation aux visiteurs présents (URG-07) : pendant une évacuation ouverte, par evacuation.manage ; un
    # exercice n'envoie rien sans choix explicite (drill_confirmed), et alors aux seuls visiteurs qui ont choisi le SMS.
    # La liste est figée sous le verrou du site, l'envoi part en job (l'appel nominal n'attend pas) ; un nouvel appel
    # renvoie aux seuls passages sans SMS parti (409 si un envoi est en cours ou si tout est parti). Journalisé avec des
    # compteurs seulement.
    def sms
      evacuation = CrossTenant::Emergency.find(params[:id], pundit_user) or raise ActiveRecord::RecordNotFound
      authorize evacuation, :update?
      drill_confirmed = ActiveModel::Type::Boolean.new.cast(params[:drill_confirmed]) == true
      result = CrossTenant::Emergency.send_sms!(evacuation, pundit_user, drill_confirmed: drill_confirmed)
      return render(json: { error: "already_sent", evacuation: CrossTenant::Emergency.status(evacuation.reload).to_h }, status: :conflict) if result.nil?

      # Demande seulement : evacuation.sms_sent garde son sens d'origine (« demandé », décision d'Axionyx du 28/11 19h41 :
      # l'historique n'est pas réinterprété) ; la remise réelle est evacuation.sms_delivered, journalisée par le job
      # (CrossTenant::Emergency.record_delivery!). Personne à prévenir : « aucun SMS » et pourquoi, jamais « envoyé ».
      counts = { "evacuation" => evacuation.public_id, "drill" => evacuation.drill, "queued" => result[:queued], "without_phone" => result[:without_phone],
                 "without_consent" => result[:without_consent], "already_sent" => result[:already_sent] }
      reason = CrossTenant::Emergency.sms_none_reason(result) if result[:queued].zero?
      if reason
        Seuil::Audit.record("evacuation.sms_none", subject: evacuation.site, after: counts.merge("reason" => reason))
      else
        Seuil::Audit.record("evacuation.sms_sent", subject: evacuation.site, after: counts)
      end
      if result[:tenants].size > 1
        Seuil::Audit.record("cross_tenant.read", subject: evacuation.site, after: { "tenants" => result[:tenants], "scope" => "emergency_sms" })
      end
      render json: { queued: result[:queued], without_phone: result[:without_phone], without_consent: result[:without_consent],
                     already_sent: result[:already_sent], reason: reason, evacuation: CrossTenant::Emergency.status(result[:evacuation]).to_h }
    rescue CrossTenant::Emergency::SmsRefused => e
      raise ActiveRecord::RecordNotFound if e.message == "forbidden"

      if e.message == "unavailable"
        Seuil::Audit.record("evacuation.sms_none", subject: evacuation.site,
                                                   after: { "evacuation" => evacuation.public_id, "drill" => evacuation.drill, "queued" => 0, "reason" => "gateway_unavailable" })
      end

      render json: { error: e.message }, status: :unprocessable_content
    end

    # PATCH /app/evacuations/:id/end (« end » est un mot réservé de Ruby : action finish).
    def finish
      evacuation = CrossTenant::Emergency.find(params[:id], pundit_user) or raise ActiveRecord::RecordNotFound
      authorize evacuation, :update?
      evacuation = CrossTenant::Emergency.end!(evacuation, pundit_user)
      EvacuationChannel.changed!(evacuation) # les appareils de l'appel passent en lecture seule
      Seuil::Audit.record("evacuation.ended", subject: evacuation.site,
                                              after: { "drill" => evacuation.drill, "evacuation" => evacuation.public_id, "report" => evacuation.report })
      render json: { evacuation: CrossTenant::Emergency.status(evacuation).to_h }
    end

    private

    def report_json(evacuation, report, missing)
      { drill: evacuation.drill, started_at: evacuation.started_at.iso8601, ended_at: evacuation.ended_at.iso8601,
        duration_s: duration_s(evacuation, report), people: report["people"], safe: report["safe"], left: report["left"],
        missing: report["missing"], points: report["points"].to_h, missing_here: missing.size }
    end

    # Évacuation terminée avant URG-06 : le rapport n'a ni durée ni non pointés (G5 18h50) ; la durée se reprend des
    # horodatages, un compteur absent s'affiche « — ».
    def duration_s(evacuation, report)
      report["duration_s"] || (evacuation.ended_at - evacuation.started_at).to_i
    end

    # Secondes sous une minute, minutes et secondes au-delà : un exercice de 27 s n'est plus « 1 min » (audit neutre 26/11).
    def duration_label(seconds)
      return t("evacuation_report.duration_seconds", seconds: seconds) if seconds < 60

      t("evacuation_report.duration_minutes", minutes: seconds / 60, seconds: format("%02d", seconds % 60))
    end

    def report_pdf(evacuation, report, missing)
      zone = evacuation.site.zone
      cells = missing.map { |row| [ roster_name(row), row.company.to_s, row.host_name || t("emergency_pdf.employee"),
                                  row.arrived_at ? I18n.l(row.arrived_at.in_time_zone(zone), format: :short) : t("emergency_pdf.declared") ] }
      others = report["missing"] ? [ report["missing"] - missing.sum(&:people), 0 ].max : "—"
      summary = t("evacuation_report.summary", duration: duration_label(duration_s(evacuation, report)), people: report["people"] || "—",
                                               safe: report["safe"] || "—", left: report["left"] || "—", missing: report["missing"] || "—", others: others)
      points = report["points"].to_h.map do |point, count|
        "#{point.present? ? evacuation.site.assembly_point_name(point) || point : t('evacuation_report.no_point')} : #{count}"
      end.join(" ; ")
      RosterPdf.new(title: t("evacuation_report.title"), site: evacuation.site, generated_at: evacuation.ended_at,
                    headers: t("evacuation_report.headers"), rows: cells,
                    banner: evacuation.drill ? t("emergency_pdf.drill_banner") : nil,
                    footer: [ summary, (t("evacuation_report.points", list: points) if points.present?) ].compact.join("\n")).render
    end
  end
end
