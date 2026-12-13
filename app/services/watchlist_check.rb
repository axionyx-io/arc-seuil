# frozen_string_literal: true

# Contrôle de la liste de surveillance (SEC-02), sous la portée de l'entité : à chaque pré-annonce (visite créée) et à
# chaque arrivée (kiosque ou poste d'accueil), le nom (et l'entreprise) de chaque visiteur est comparé à la liste :
# - correspondance stricte : nom normalisé égal (accents, casse, ordre prénom/nom) ;
# - correspondance approchante : Jaro-Winkler ≥ seuil (0,92 par défaut, Q-L3-1) sur le nom complet, l'entreprise
#   devant aussi se ressembler quand elle est renseignée des deux côtés.
# Une correspondance crée une alerte (sans doublon pour la même entrée et la même visite ou le même passage) et prévient
# discrètement les seuls watchlist.manage de l'entité : signal temps réel sans contenu, e-mail sans nom. RIEN ne change
# pour le visiteur, l'hôte ni le kiosque : le contrôle tourne de la même façon avec ou sans correspondance.
module WatchlistCheck
  THRESHOLD = 0.92
  COMPANY_THRESHOLD = 0.85

  # Nom qui ne se compare à rien (sans lettre ni chiffre) : le contrôle échoue au lieu de passer à vide ; à l'arrivée,
  # l'échec retient badge et Wi-Fi (échec fermé, G5 PC1, ArrivalRecorder) ; à la pré-annonce, le job échoue.
  class UncheckableName < StandardError; end

  module_function

  # Pré-annonce : chaque visiteur de la visite.
  # Une fiche impossible à contrôler (UncheckableName) n'empêche ni le contrôle des autres visiteurs ni l'avis des alertes
  # déjà créées : la sécurité est prévenue, PUIS le job échoue (lot du 11/12, revue de code 16h42).
  # Un nom impossible à comparer est lui-même SIGNALÉ (alerte « uncheckable », sans entrée ni nom au journal) par le même
  # chemin que les correspondances.
  def visit!(visit)
    alerts = []
    failure = nil
    visit.visit_visitors.includes(:visitor).each do |vv|
      alerts.concat(check(vv.visitor, visit: visit, trigger: "visit"))
    rescue UncheckableName => e
      failure = e
      alerts << uncheckable!(vv.visitor, visit: visit, trigger: "visit")
    end
    notify!(alerts.compact)
    raise failure if failure

    alerts.compact
  end

  # Identité comparée qui n'est pas une fiche : nom de la personne venue avec l'entreprise DÉCLARÉE à la borne.
  Probe = Data.define(:first_name, :last_name, :company)

  # Arrivée : rend les alertes ouvertes de ce passage (une personne interdite retient le badge automatique, Q-L3-2).
  # Point 2 de la fiche V2 (B1/B2) : la fiche (celle du jeton « déjà venu » présenté, même retiré, sinon celle du passage)
  # ET ce qui a été déclaré (nom tapé, entreprise du passage), listes propre et partagée ; une alerte par entrée.
  # Comme à la pré-annonce : une identité impossible à comparer n'empêche pas de contrôler les autres ; la sécurité est
  # prévenue de tout, PUIS le contrôle échoue (échec fermé : badge et Wi-Fi retenus, ArrivalRecorder).
  def arrival!(check_in)
    alerts = []
    failure = nil
    arrival_identities(check_in).each do |identity, matched_on|
      alerts.concat(check(identity, visit: check_in.visit, check_in: check_in, trigger: "arrival", matched_on: matched_on,
                                    visitor: check_in.visitor))
    rescue UncheckableName => e
      failure = e
      alerts << uncheckable!(check_in.visitor, visit: check_in.visit, check_in: check_in, trigger: "arrival")
    end
    notify!(alerts.compact)
    raise failure if failure

    WatchlistAlert.open.where(check_in: check_in).to_a
  end

  # Alerte « nom impossible à comparer » (une par visiteur et par visite ou passage), rangée « banned » : la sécurité
  # vérifie la personne elle-même. Rend nil si elle existe déjà.
  def uncheckable!(visitor, visit:, trigger:, check_in: nil)
    scope = WatchlistAlert.where(visitor: visitor, match_kind: "uncheckable", trigger: trigger)
    scope = check_in ? scope.where(check_in: check_in) : scope.where(visit: visit, check_in: nil)
    return if scope.exists?

    alert = WatchlistAlert.create!(visitor: visitor, visit: visit, check_in: check_in, trigger: trigger, entry_kind: "banned",
                                   match_kind: "uncheckable", score: 0)
    Seuil::Audit.record("watchlist_alert.raised", actor: "watchlist", subject: ActsAsTenant.current_tenant,
                                                  after: { "alert" => alert.public_id, "trigger" => trigger, "match" => "uncheckable",
                                                           "kind" => "banned" })
    alert
  end

  # [identité, « card » | « declared »] : la fiche d'abord (jeton présenté, sinon le contact du passage), puis le nom tapé
  # s'il a mené à un autre contact (jeton retiré), puis l'entreprise déclarée si elle diffère de celle de la fiche.
  def arrival_identities(check_in)
    person = check_in.visitor
    card = check_in.presented_card || person
    identities = [ [ card, "card" ] ]
    identities << [ person, "declared" ] if person && person != card
    declared = check_in.declared_company
    if person && declared.present? && WatchlistEntry.normalize_name(declared) != WatchlistEntry.normalize_name(card&.company)
      identities << [ Probe.new(first_name: person.first_name, last_name: person.last_name, company: declared), "declared" ]
    end
    identities
  end

  # identity : la fiche comparée (ou une Probe) ; visitor : la personne du passage, portée par l'alerte (par défaut la fiche).
  def check(identity, visit:, trigger:, check_in: nil, matched_on: nil, visitor: identity)
    return [] if identity.nil?

    own = check_own(identity, visit: visit, trigger: trigger, check_in: check_in, matched_on: matched_on, visitor: visitor)
    # Liste partagée à l'ARRIVÉE seulement (revue de sécurité, MEDIUM-1) : à la pré-annonce, une entité pourrait
    # sonder nom par nom la liste de sa voisine sans que personne ne vienne ; à l'arrivée, la personne est là.
    return own unless trigger == "arrival"

    own + check_shared(identity, visit: visit, trigger: trigger, check_in: check_in, matched_on: matched_on, visitor: visitor)
  end

  # Liste partagée du site (SEC-04) : correspondance avec la liste d'une autre entité du site, à double accord, à
  # l'arrivée seulement ; l'alerte, chez l'entité visitée, ne garde que l'entité d'origine et une empreinte de l'entrée.
  def check_shared(identity, visit:, trigger:, check_in: nil, matched_on: nil, visitor: identity)
    site = check_in&.site || visit&.site
    CrossTenant::WatchlistShare.matches(identity, site: site, tenant: ActsAsTenant.current_tenant).filter_map do |match|
      scope = WatchlistAlert.where(shared_entry_digest: match.entry_digest, trigger: trigger)
      scope = check_in ? scope.where(check_in: check_in) : scope.where(visit: visit, check_in: nil)
      next if scope.exists?

      alert = WatchlistAlert.create!(visitor: visitor, visit: visit, check_in: check_in, trigger: trigger, entry_kind: match.entry_kind,
                                     match_kind: match.match_kind, score: match.score, shared_source_tenant_id: match.source_tenant_id,
                                     shared_entry_digest: match.entry_digest, matched_on: matched_on)
      Seuil::Audit.record("watchlist_alert.raised", actor: "watchlist", subject: ActsAsTenant.current_tenant,
                                                    after: { "alert" => alert.public_id, "trigger" => trigger, "match" => match.match_kind,
                                                             "kind" => match.entry_kind, "shared" => true })
      alert
    end
  end

  def check_own(identity, visit:, trigger:, check_in: nil, matched_on: nil, visitor: identity)
    matches(identity).filter_map do |entry, kind, score|
      scope = WatchlistAlert.where(watchlist_entry: entry, trigger: trigger)
      scope = check_in ? scope.where(check_in: check_in) : scope.where(visit: visit, check_in: nil)
      next if scope.exists?

      alert = WatchlistAlert.create!(watchlist_entry: entry, visitor: visitor, visit: visit, check_in: check_in, trigger: trigger,
                                     entry_kind: entry.kind, match_kind: kind, score: score, matched_on: matched_on)
      Seuil::Audit.record("watchlist_alert.raised", actor: "watchlist", subject: ActsAsTenant.current_tenant,
                                                    after: { "alert" => alert.public_id, "trigger" => trigger, "match" => kind,
                                                             "kind" => entry.kind })
      alert
    end
  end

  # [entrée, « strict » | « approximate », score] pour chaque entrée de la liste de l'entité qui correspond.
  def matches(visitor) = match_entries(visitor, WatchlistEntry.all)

  # Même règle de correspondance sur une liste donnée (liste partagée du site, SEC-04, par CrossTenant::WatchlistShare).
  def match_entries(visitor, entries)
    # Fiche anonymisée par la purge ou l'effacement (« — ») : plus personne à reconnaître, ne correspond à rien (comme avant).
    return [] if visitor.respond_to?(:anonymized_at) && visitor.anonymized_at.present?

    needle = WatchlistEntry.normalize_name(visitor.last_name, visitor.first_name)
    # Nom sans lettre ni chiffre (fiche antérieure à la validation du nom) : le contrôle ne saute JAMAIS en silence
    # (lot du 11/12) ; il échoue, et l'arrivée ou la pré-annonce avec lui. Une fiche anonymisée n'est plus contrôlée.
    raise UncheckableName, "nom sans lettre ni chiffre : contrôle de la liste de surveillance impossible" if needle.empty?

    company = WatchlistEntry.normalize_name(visitor.company)
    entries.filter_map do |entry|
      next [ entry, "strict", 1.0 ] if entry.name_normalized == needle

      score = DidYouMean::JaroWinkler.distance(entry.name_normalized.to_s, needle)
      next if score < THRESHOLD

      entry_company = WatchlistEntry.normalize_name(entry.company)
      next if company.present? && entry_company.present? && DidYouMean::JaroWinkler.distance(company, entry_company) < COMPANY_THRESHOLD

      [ entry, "approximate", score.round(3) ]
    end
  end

  # Prévient la sécurité, en job (G5 PC1, LOW : une correspondance n'ajoute à l'arrivée qu'une insertion et une mise en
  # file, pas un e-mail par destinataire) : signal temps réel sans contenu et un e-mail sans nom à chaque watchlist.manage.
  def notify!(alerts)
    return if alerts.empty? || Current.preview?

    # Une alerte « uncheckable » n'est pas une personne interdite avérée : le texte de l'e-mail le dit selon le moment.
    banned = alerts.any? { |alert| alert.banned? && alert.match_kind != "uncheckable" }
    uncheckable = alerts.find { |alert| alert.match_kind == "uncheckable" }&.trigger
    WatchlistNotifyJob.perform_later(alerts.size, banned, uncheckable)
  end

  def deliver!(count, banned, uncheckable = nil)
    tenant = ActsAsTenant.current_tenant
    WatchlistChannel.changed!(tenant)
    recipients(tenant).each do |user|
      Notifier.email(mailer: "SecurityMailer", action: "watchlist_alert", to: user.email, locale: tenant.default_locale, visit: nil,
                     params: { tenant: tenant, count: count, banned: banned, uncheckable: uncheckable })
    rescue StandardError => e
      Rails.logger.error({ event: "watchlist_alert.notify_failed", error: e.class.name }.to_json)
    end
  end

  def recipients(tenant)
    roles = Role.where(tenant_id: [ nil, tenant.id ]).select { |role| role.permission?(Seuil::Permissions::WATCHLIST_MANAGE) }
    User.where(active: true, id: RoleAssignment.where(role_id: roles.map(&:id)).select(:user_id)).where.not(email: [ nil, "" ])
  end
end
