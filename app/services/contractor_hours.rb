# frozen_string_literal: true

# Heures de présence des intervenants par entreprise (STA-05, PLAN du lot 4 l.121), sous la portée de l'entité :
# - `rows(day, sites:)` calcule, pour un jour (fuseau du site), passages, personnes, minutes et présences sans départ
#   pointé par site, type « intervenant » et entreprise ; aucun nom de personne ;
# - `store!(day)` les enregistre (contractor_stats) en remplaçant ceux du jour ; `catch_up!` agrège
#   chaque jour passé qui a des passages d'intervenants conservés sans agrégat : la nuit (StatisticsJob) et AVANT
#   chaque purge (RetentionPurgeJob), si bien que les heures survivent à l'effacement des visites (RGPD-02) ;
# - `report`/`cells` assemblent la période : agrégats enregistrés jusqu'à avant-hier, calcul à la volée pour hier,
#   aujourd'hui et tout jour encore conservé sans agrégat.
# Intervenants : les types dont la clé ou le profil d'accès est « contractor ». Heures = départ pointé − arrivée ; une
# présence encore ouverte ou close par le départ automatique (REC-08, heure réglée et non observée) est comptée à part
# (« sans départ pointé »), sans heures. Entreprises regroupées sans tenir compte de la casse ni des espaces. Le calcul
# et à la volée ne lisent jamais un passage déjà passé par la purge (plus vieux que le seuil de la DERNIÈRE purge) : un
# passage signé y est gardé anonymisé et fausserait le regroupement. Un jour échu mais pas encore purgé reste lu : la
# purge l'agrège juste avant de l'effacer.
# Entreprise (décision d'Axionyx du 14/11 03h26, en attendant Axionyx, PLAN l.196) : pour un indépendant, c'est son nom.
# Par défaut l'agrégat n'en garde AUCUNE (totaux par jour, site et type d'intervenant) ; le détail par entreprise se
# calcule à la volée sur les passages encore intacts, rien n'est stocké. Si l'entité active contractor_company_stats,
# l'agrégat garde l'entreprise chiffrée, l'efface avec les passages (même durée de conservation, RetentionPurge) et à
# l'effacement d'une personne (RGPD-04, DataSubject) ; désactiver le réglage efface celles déjà gardées.
module ContractorHours
  CONTRACTOR = "contractor"
  CATCH_UP_MAX = 400

  module_function

  def types
    VisitorType.where(key: CONTRACTOR).or(VisitorType.where(access_profile: CONTRACTOR))
  end

  # Premier jour que la dernière purge des visites n'a pas touché (sa date moins la durée de la règle « visits ») ; nil
  # tant qu'aucune purge n'est passée : tous les passages sont intacts. Approximation assumée : une durée modifiée
  # depuis la dernière purge déplace ce seuil d'autant.
  def intact_from
    rule = RetentionRule.find_by(data_type: "visits")
    rule&.last_purge_at && (rule.last_purge_at.to_date - rule.days)
  end

  def rows(day, sites:)
    type_ids = types.pluck(:id)
    now = Time.current
    sites.flat_map do |site|
      check_ins = CheckIn.joins(:visit).where(site_id: site.id, arrived_at: day.in_time_zone(site.zone).all_day,
                                              visits: { visitor_type_id: type_ids }).includes(:visitor, :visit).to_a
      check_ins.group_by { |c| [ c.visit.visitor_type_id, company_of(c)&.downcase ] }.map do |(type_id, _), group|
        minutes = group.map { |c| minutes(c) }
        { site_id: site.id, day: day, visitor_type_id: type_id, company: company_of(group.first), stays: group.size,
          people: group.map(&:visitor_id).uniq.size, minutes: minutes.compact.sum, open: minutes.count(nil),
          created_at: now, updated_at: now }
      end
    end
  end

  def keep_companies?
    ActsAsTenant.current_tenant.contractor_company_stats
  end

  def store!(day)
    computed = rows(day, sites: ActsAsTenant.current_tenant.sites.to_a)
    computed = without_companies(computed) unless keep_companies?
    ContractorStat.transaction do
      ContractorStat.where(day: day).delete_all
      # create! et non insert_all : l'entreprise doit passer par le chiffrement du modèle.
      computed.each { |row| ContractorStat.create!(row) }
    end
    computed.size
  end

  # Jours passés (et encore conservés) qui ont des passages d'intervenants sans agrégat ; borné par passage. Le jour
  # se lit dans le fuseau de chaque site : aucun jour voisin vide n'est jamais candidat.
  def catch_up!(today: Date.current)
    stored = ContractorStat.distinct.pluck(:day).to_set
    days = retained_days(intact_from, today - 1, sites: ActsAsTenant.current_tenant.sites.to_a)
    days = days.reject { |d| stored.include?(d) }.first(CATCH_UP_MAX)
    days.each { |day| store!(day) }
    days.size
  end

  # Jours locaux (fuseau du site) des passages d'intervenants intacts entre from (nil : sans borne) et to.
  def retained_days(from, to, sites:)
    return [] if from && to < from

    zones = sites.to_h { |s| [ s.id, s.zone ] }
    CheckIn.joins(:visit).where(site_id: zones.keys, visits: { visitor_type_id: types.select(:id) },
                                arrived_at: (from && (from - 1).beginning_of_day)..(to + 1).end_of_day)
           .pluck(:site_id, :arrived_at).map { |site_id, at| at.in_time_zone(zones.fetch(site_id)).to_date }
           .uniq.select { |d| (from.nil? || d >= from) && d <= to }.sort
  end

  # Entreprise non gardée (défaut) : un jour encore intact se recalcule à la volée (détail par entreprise sans rien
  # stocker), l'agrégat ne sert qu'aux jours déjà purgés. Entreprise gardée : l'agrégat sert dès qu'il existe.
  def period_rows(from, to, sites:, today: nil)
    today ||= Statistics.local_today(sites)
    live_from = today - (Statistics::LIVE_DAYS - 1)
    intact = intact_from
    scope = ContractorStat.where(day: from..to, site_id: sites.map(&:id)).where(day: ...live_from)
    scope = intact ? scope.where(day: ...intact) : scope.none unless keep_companies?
    stored = scope.to_a.map { |s| s.attributes.symbolize_keys.slice(:site_id, :day, :visitor_type_id, :company, :stays, :people, :minutes, :open) }
    stored_days = stored.map { |r| r[:day] }.to_set
    gaps = retained_days([ from, intact ].compact.max, [ to, live_from - 1 ].min, sites: sites).reject { |d| stored_days.include?(d) }
    stored + (gaps + ([ from, live_from ].max..to).to_a).uniq.flat_map { |day| rows(day, sites: sites) }
  end

  def report(from, to, sites:, today: nil)
    list = period_rows(from, to, sites: sites, today: today)
    companies = list.group_by { |r| r[:company]&.downcase }.map { |_, group| summary(group) }.sort_by { |c| [ -c[:hours], c[:company].to_s ] }
    { from: from.iso8601, to: to.iso8601, companies: companies, total_hours: hours(list),
      intact_from: intact_from&.iso8601 }
  end

  # Lignes du CSV : entreprise × jour (aucun nom de personne).
  def cells(from, to, sites:, today: nil)
    period_rows(from, to, sites: sites, today: today).group_by { |r| [ r[:company]&.downcase, r[:day] ] }
                                                     .sort_by { |(company, day), _| [ company.to_s, day ] }.map do |(_, day), group|
      [ group.first[:company].to_s, day.iso8601, group.sum { |r| r[:stays] }, group.sum { |r| r[:people] }, hours(group), group.sum { |r| r[:open] } ]
    end
  end

  # Personnes : somme des personnes distinctes de chaque jour (personnes × jours), seule mesure qu'un agrégat sans nom
  # puisse garder.
  def summary(group)
    { company: group.first[:company], visits: group.sum { |r| r[:stays] }, people: group.sum { |r| r[:people] },
      days: group.map { |r| r[:day] }.uniq.size, hours: hours(group), open: group.sum { |r| r[:open] } }
  end

  # Totaux par site et type, sans entreprise.
  def without_companies(rows)
    rows.group_by { |r| r.values_at(:site_id, :visitor_type_id) }.map do |_, group|
      group.first.merge(company: nil, **%i[stays people minutes open].to_h { |k| [ k, group.sum { |r| r[k] } ] })
    end
  end

  # Purge (RetentionPurge#run!) : l'entreprise suit la durée de conservation des passages ; les heures restent.
  def expire_companies!(before)
    ContractorStat.where(day: ...before).where.not(company: nil).update_all(company: nil) # rubocop:disable Rails/SkipsModelValidations
  end

  # Réglage désactivé : toutes les entreprises déjà gardées sont effacées.
  def forget_all_companies!
    ContractorStat.where.not(company: nil).update_all(company: nil) # rubocop:disable Rails/SkipsModelValidations
  end

  # Effacement d'une personne (RGPD-04) : son entreprise (pour un indépendant, son nom) quitte les agrégats, qui gardent
  # leurs heures sous « sans entreprise » ; comparaison sans casse ni espaces, comme le regroupement. Lignes touchées.
  def forget_company!(company)
    key = company.to_s.squish.downcase.presence
    return 0 unless key

    ContractorStat.where.not(company: nil).find_each.count { |stat| stat.company.to_s.squish.downcase == key && stat.update!(company: nil) }
  end

  def hours(group)
    (group.sum { |r| r[:minutes].to_i } / 60.0).round(1)
  end

  def company_of(check_in)
    check_in.shown_company.to_s.squish.presence
  end

  # Départ pointé seulement : un départ automatique (REC-08) n'est pas une heure observée, il compte « sans départ ».
  def minutes(check_in)
    return nil if check_in.left_at.nil? || check_in.departure_origin == AutoCheckout::ORIGIN

    ((check_in.left_at - check_in.arrived_at) / 60).round
  end
end
