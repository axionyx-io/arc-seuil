# frozen_string_literal: true

# Annonces des visites d'entreprise dans l'intranet (INT-05, Q-L2-13), sous la portée de l'entité :
# - seulement les visites cochées « à annoncer » (case cochée par défaut selon le type), encore attendues, à venir ;
# - contenu minimal : titre (saisi, sinon « Visite de <entreprise> »), date, site, entreprise visiteuse, public visé
#   (VIS-12) ; jamais le motif ; les noms des visiteurs seulement si l'entité l'a activé (Q-L3-7), sinon aucun nom ;
# - publication et retrait par l'adaptateur intranet en job (IntranetSyncJob) à la création, à la modification et à
#   l'annulation ; flux JSON/RSS sous jeton d'entité (/api/v1/announcements), calculé depuis la base.
module IntranetAnnouncements
  HORIZON = 30.days
  FEED_LIMIT = 100

  module_function

  def announced?(visit)
    visit.announce && %w[expected arrived].include?(visit.status) && visit.ends_at.future?
  end

  def feed(now: Time.current)
    # Borne basse large (veille) : minuit UTC excluait une visite commencée entre minuit et 01:00 (02:00 l'été) à l'heure
    # du site et encore en cours ; la règle « pas encore terminée » (ends_at) tranche ensuite (29/11).
    Visit.where(announce: true, status: %w[expected arrived]).where(scheduled_at: (now - 1.day)..(now + HORIZON))
         .includes(:site, :tenant, visit_visitors: :visitor).order(:scheduled_at).limit(FEED_LIMIT)
         .select { |visit| visit.ends_at > now } # même règle que announced? : une visite terminée n'est plus annoncée
         .map { |visit| announcement(visit) }
  end

  def announcement(visit)
    company = companies(visit).first
    title = visit.announcement_title.presence || I18n.t("intranet.default_title", company: company.presence || visit.site.name,
                                                                                    locale: visit.tenant.default_locale)
    Seuil::Adapters::Intranet::Announcement.new(id: visit.public_id, title: title, starts_at: visit.scheduled_at, site: visit.site.name,
                                                company: company, tenant: visit.tenant.name, audience: visit.announcement_audience,
                                                visitors: visitor_names(visit))
  end

  # Noms des visiteurs (VIS-12) : seulement si l'entité a activé l'option, et pour une visite créée APRÈS l'activation
  # (son invitation a porté l'information ; les invités prévenus avant ne voient jamais leur nom publié).
  def visitor_names(visit)
    return [] unless names_published?(visit)

    visit.visit_visitors.reject { |vv| vv.status == "cancelled" }.map { |vv| vv.visitor.full_name }
  end

  def companies(visit)
    visit.visit_visitors.reject { |vv| vv.status == "cancelled" }.filter_map { |vv| vv.visitor.company.presence }.uniq
  end

  # Noms publiés si l'option est active ET si la visite a été créée sous l'option (visits.intranet_names, posé à la
  # création et copié par les occurrences et les scissions de série) : seuls des invités informés voient leur nom.
  def names_published?(visit)
    visit.tenant.intranet_visitor_names && visit.intranet_names
  end

  # Après un changement de l'option des noms : chaque annonce déjà publiée est republiée (noms retirés ou non).
  def resync_published!
    Visit.where(announce: true).where.not(intranet_published_at: nil).find_each { |visit| IntranetSyncJob.perform_later(visit) }
  end

  def changed!(visit)
    IntranetSyncJob.perform_later(visit) if visit.announce || visit.intranet_published_at
  end

  # Exécuté par IntranetSyncJob : publie, met à jour ou retire selon l'état de la visite.
  def sync!(visit, adapter: Seuil::Adapters.for(:intranet, tenant: visit.tenant))
    return if adapter.unlinked? # aucun intranet relié (« none ») : rien n'est publié ni présenté comme publié

    if announced?(visit)
      adapter.publish(announcement(visit))
      visit.update_columns(intranet_published_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      Seuil::Audit.record("intranet.published", subject: visit, after: { "adapter" => adapter.label })
    elsif visit.intranet_published_at
      adapter.unpublish(Seuil::Adapters::Intranet::PublicationRef.new(id: visit.public_id, status: "published"))
      visit.update_columns(intranet_published_at: nil) # rubocop:disable Rails/SkipsModelValidations
      Seuil::Audit.record("intranet.withdrawn", subject: visit, after: { "adapter" => adapter.label })
    end
  end
end
