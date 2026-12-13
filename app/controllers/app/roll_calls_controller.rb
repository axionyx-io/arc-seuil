# frozen_string_literal: true

module App
  # Appel nominal d'une évacuation (URG-03), sur smartphone ou tablette : liste de toutes les entités du site (Q-L2-2),
  # marquage « en sécurité » d'un toucher à un point de rassemblement, annulation, synchronisation par EvacuationChannel.
  # evacuation.manage dans une entité qui dessert le site ; évacuation terminée : lecture seule (409 en écriture).
  class RollCallsController < BaseController
    def show
      evacuation = find_evacuation
      site = evacuation.site
      rows = CrossTenant::Emergency.roster(site, pundit_user, evacuation: evacuation)
      total = rows.sum(&:people) # en personnes, groupes compris (audit neutre du 26/11)
      safe = rows.select { |r| r.marked_at || r.left_at }.sum(&:people)
      render json: {
        evacuation: CrossTenant::Emergency.status(evacuation).to_h,
        site: { name: site.name, time_zone: site.time_zone,
                assembly_points: site.assembly_point_list.map { |p| { key: p["key"], name: site.assembly_point_name(p["key"]) } } },
        counts: { total: total, safe: safe, missing: total - safe },
        rows: rows.map { |row| row_json(row, site) }
      }
    end

    def mark
      evacuation = find_evacuation
      return render(json: { error: "ended" }, status: :conflict) if evacuation.ended_at

      point = params[:point].to_s
      unless evacuation.site.assembly_point_list.any? { |p| p["key"] == point }
        return render(json: { error: "invalid", details: [ t("app.roll_call.unknown_point") ] }, status: :unprocessable_content)
      end

      result = CrossTenant::Emergency.mark!(evacuation, params.expect(:check_in), point: point, context: pundit_user)
      return render(json: { error: "ended" }, status: :conflict) if result == :ended
      raise ActiveRecord::RecordNotFound if result.nil?

      mark, created = result
      if created
        Seuil::Audit.record("roll_call.marked", subject: evacuation.site,
                                                after: { "evacuation" => evacuation.public_id, "point" => point, "check_in" => mark.subject.public_id })
        EvacuationChannel.changed!(evacuation)
      end
      render json: { marked: true, point: mark.assembly_point, already: !created }
    end

    def unmark
      evacuation = find_evacuation
      return render(json: { error: "ended" }, status: :conflict) if evacuation.ended_at

      removed = CrossTenant::Emergency.unmark!(evacuation, params.expect(:check_in))
      return render(json: { error: "ended" }, status: :conflict) if removed == :ended
      raise ActiveRecord::RecordNotFound unless removed

      # Trace de la marque retirée (passage, point, heure, auteur de la marque), jamais le nom de la personne.
      Seuil::Audit.record("roll_call.unmarked", subject: evacuation.site, after: removed.merge("evacuation" => evacuation.public_id))
      EvacuationChannel.changed!(evacuation)
      render json: { marked: false }
    end

    private

    def find_evacuation
      evacuation = CrossTenant::Emergency.find(params[:evacuation_id], pundit_user) or raise ActiveRecord::RecordNotFound
      authorize evacuation, :roll_call?
      evacuation
    end

    def row_json(row, site)
      zone = site.zone
      { tenant: row.tenant_name, check_in_id: row.check_in_id, visitor: row.visitor_name, company: row.company, host: row.host_name, employee: row.employee?,
        participants: row.participants, people: row.people, left_at: row.left_at&.in_time_zone(zone)&.iso8601,
        badge_number: row.badge_number, # V2-13 : badge numéroté, pour reconnaître la personne à l'appel
        mark: row.marked_at && { point: row.mark_point, point_name: site.assembly_point_name(row.mark_point),
                                 marked_at: row.marked_at.in_time_zone(zone).iso8601, marked_by: row.marked_by } }
    end
  end
end
