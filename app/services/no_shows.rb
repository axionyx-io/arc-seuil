# frozen_string_literal: true

# Statut « absent » (REC-01, revue du 12/11, T6) : une fois la journée d'une visite finie dans le fuseau de son site,
# chaque participant encore « attendu » devient « absent », et la visite aussi si personne n'est venu. Pas avant : un
# retard d'une heure ne fait pas d'absent, le registre du jour reste juste. Les liens signés encore actifs de ces
# participations sont révoqués. Rattrapage : toutes les journées finies, quelle que soit leur date. Audit par site
# (comptes seulement), statistiques des journées déjà agrégées recalculées, webhook « visit.updated » par visite
# touchée (INT-08). Appelé sous la portée de l'entité.
module NoShows
  module_function

  # Retourne { site => nombre de participations passées à « absent » } pour l'entité courante.
  def mark!(now: Time.current)
    ActsAsTenant.current_tenant.sites.find_each.each_with_object({}) do |site, done|
      start_of_today = now.in_time_zone(site.zone).beginning_of_day
      late = VisitVisitor.joins(:visit).where(status: "expected", visits: { site_id: site.id, scheduled_at: ...start_of_today })
                         .where.not(visits: { status: "cancelled" }).includes(:visit).to_a
      next if late.empty?

      days = mark_participations!(late, site)
      done[site] = late.size
      Seuil::Audit.record("visit.no_show", subject: site, after: { "participations" => late.size, "days" => days.size })
      refresh_statistics!(days)
    end
  end

  def mark_participations!(late, site)
    late.group_by(&:visit).each_with_object(Set.new) do |(visit, participations), days|
      Visit.transaction do
        participations.each do |participation|
          participation.update!(status: "no_show")
          VisitLink.revoke_for!(visit, visitor: participation.visitor)
        end
        visit.update!(status: "no_show") if visit.status == "expected" && visit.visit_visitors.where.not(status: %w[no_show cancelled]).none?
        Webhooks.emit_after_commit!("visit.updated", visit) # INT-08 : participants passés « absent » (revue de code, LOW)
      end
      days << visit.scheduled_at.in_time_zone(site.zone).to_date
    end
  end

  # Les journées déjà agrégées (avant-hier et plus anciennes) sont recalculées ; hier et aujourd'hui se calculent à la
  # volée (Statistics::LIVE_DAYS).
  def refresh_statistics!(days)
    stored = DailyStat.where(day: days.to_a).distinct.pluck(:day)
    stored.each { |day| Statistics.store!(day) }
  end
end
