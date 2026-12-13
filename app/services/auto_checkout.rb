# frozen_string_literal: true

# Départ automatique du soir (REC-08, revue du 12/11, T3) : à l'heure « Départ automatique à » d'un site (fuseau du
# site), chaque visiteur encore présent de l'entité part, par le même chemin qu'un départ à l'accueil (participation et
# visite « partie », audit `check_in.left`, puis badge retiré, Wi-Fi coupé, présents rafraîchis), avec l'origine
# « auto » et l'heure RÉGLÉE comme heure de départ (pas l'heure du passage de la tâche). Rattrapage : un passage
# oublié d'un soir précédent part à l'heure réglée de son propre jour. Rapport : un e-mail par site et par passage aux
# personnes qui voient les présents (presence.read_all), sans aucun nom (NOT-04). Appelé sous la portée de l'entité.
# Évacuation (URG-01, audit du 16/11, HAUTE) : aucun départ automatique sur un site tant qu'une évacuation y est ouverte
# (la liste d'urgence et l'appel gardent tout le monde) ; le passage suivant la clôture rattrape, à l'heure réglée si
# elle précède l'évacuation et la clôture, sinon à la clôture : jamais une heure qui ferait sortir quelqu'un d'une
# évacuation à laquelle il était présent.
module AutoCheckout
  ORIGIN = "auto"

  module_function

  # Retourne { site => nombre de départs } pour l'entité courante.
  def run!(now: Time.current)
    tenant = ActsAsTenant.current_tenant
    tenant.sites.where.not(auto_checkout_at: nil).find_each.each_with_object({}) do |site, done|
      next if CrossTenant::Emergency.ongoing(site)

      departed = CheckIn.where(site: site, left_at: nil).order(:arrived_at).filter_map do |check_in|
        at = departure_time(site, check_in)
        next if at > now

        depart!(check_in, at)
      end
      next if departed.empty?

      done[site] = departed.size
      report!(tenant, site, departed.size, now)
    end
  end

  # Heure de départ automatique du jour d'arrivée (fuseau du site) ; une arrivée après cette heure part le lendemain.
  def cutoff_for(site, arrived_at)
    local = arrived_at.in_time_zone(site.zone)
    time = site.auto_checkout_at
    cutoff = local.change(hour: time.hour, min: time.min, sec: 0)
    cutoff <= local ? cutoff + 1.day : cutoff
  end

  # Heure réglée du jour d'arrivée, repoussée à la clôture de toute évacuation du site que la personne a connue (arrivée
  # avant son début) et qui s'est terminée après cette heure.
  def departure_time(site, check_in)
    cutoff = cutoff_for(site, check_in.arrived_at)
    [ cutoff, *CrossTenant::Emergency.ended_after(site, since: check_in.arrived_at, after: cutoff) ].max
  end

  def depart!(check_in, at)
    departed = ActiveRecord::Base.transaction do
      check_in.lock!
      check_in.left_at.nil? ? ArrivalRecorder.depart!(check_in, origin: ORIGIN, at: at) : nil
    end
    return nil unless departed # parti entre-temps (borne, accueil)

    ArrivalRecorder.after_departure!(check_in)
    check_in
  end

  def report!(tenant, site, count, now)
    recipients(tenant).each do |email|
      Notifier.email(mailer: "ReceptionMailer", action: "auto_departures", to: email, locale: tenant.default_locale, visit: nil,
                     params: { tenant: tenant, site: site, count: count, day: now.in_time_zone(site.zone).to_date.iso8601 })
    end
  end

  def recipients(tenant)
    roles = Role.where(tenant_id: [ nil, tenant.id ]).select { |role| role.permission?(Seuil::Permissions::PRESENCE_READ_ALL) }
    User.where(active: true, id: RoleAssignment.where(role_id: roles.map(&:id)).select(:user_id)).where.not(email: [ nil, "" ]).pluck(:email).uniq
  end
end
