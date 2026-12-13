# frozen_string_literal: true

# Hôtes d'une entité dans l'annuaire (ADM-03, KIO-04). Une personne est hôte de l'entité si l'un de ses
# groupes d'annuaire lui donne un rôle dans cette entité (group_role_mappings) : sur un annuaire commun à
# plusieurs sociétés, Acme ne trouve jamais un collaborateur de Globex. La recherche passe par l'adaptateur
# annuaire (≥ 3 caractères) ; le résultat ne porte ni e-mail ni téléphone (KIO-09).
#
# Annuaire en panne (résilience, leçon de la panne Microsoft 365 des 12-13/11/2026) : une panne de l'annuaire (LDAP,
# Active Directory, demain Entra ID) ne doit jamais empêcher d'enregistrer un visiteur, sans quoi il manquerait sur la
# liste d'urgence. Indisponibilité ou délai dépassé : coupe-circuit ouvert 30 s (Seuil::CircuitBreaker) et recherche
# dans la copie locale des collaborateurs, tenue à jour chaque heure par la synchronisation (DirectorySyncJob) :
# utilisateurs actifs de l'annuaire qui détiennent, dans cette entité, un rôle déduit d'un des groupes d'hôtes (même
# règle que `host?`). Les règles du site (ADM-03) s'appliquent pareil. La copie ne sert qu'à choisir un hôte, jamais
# à authentifier ; un collaborateur parti depuis la dernière synchronisation peut y figurer jusqu'à la suivante.
class TenantDirectory
  MIN_QUERY = 3
  # Un annuaire renvoie aussi des personnes d'autres entités : on en lit davantage avant de filtrer.
  OVERFETCH = 5

  Host = Data.define(:login, :name, :department)
  HOST_TOKEN_TTL = 30.minutes

  # Identifiant opaque d'un hôte pour le kiosque (relecture b07) : le login, qui peut être une adresse e-mail,
  # ne sort jamais vers la tablette ; le jeton CHIFFRÉ (Seuil::SealedToken :
  # signé seulement, il laissait lire le login une fois décodé), lié à l'entité, revient avec l'arrivée.
  def self.host_token(login, tenant)
    Seuil::SealedToken.generate(:kiosk_host, { "l" => login, "t" => tenant.public_id }, purpose: "kiosk_host", expires_in: HOST_TOKEN_TTL)
  end

  def self.host_from_token(token, tenant)
    data = Seuil::SealedToken.read(:kiosk_host, token, purpose: "kiosk_host")
    data["l"] if data.is_a?(Hash) && data["t"] == tenant.public_id
  end

  # Au-delà, une requête ou un login n'est jamais envoyé à l'annuaire (revue sécurité 2a6bf76) : un filtre géant ne doit
  # ni charger l'annuaire ni ressembler à une panne.
  MAX_QUERY = 100
  # Recherche d'un HÔTE par son nom (gardée par la V2-3 ; la recherche d'un visiteur par nom n'existe plus) : au moins
  # MIN_QUERY (3) lettres dans un même mot (« m c » ne suffit pas, relecture b11).
  def self.query_ok?(query)
    Visitor.normalize_name(query).split.map(&:length).max.to_i >= MIN_QUERY
  end
  MAX_LOGIN = 128
  UNAVAILABLE = [ Seuil::Adapters::Directory::Base::Unavailable ].freeze
  UNREACHABLE = [ Seuil::Adapters::Directory::Base::Unreachable ].freeze

  def initialize(tenant, adapter: Seuil::Adapters.for(:directory))
    @tenant = tenant
    @adapter = adapter
  end

  # Vrai si la dernière lecture a dû se rabattre sur la copie locale (annuaire en panne).
  def degraded? = @degraded == true

  # Hôtes de l'entité dont le nom ou le login contient la requête ; `site_settings` restreint aux hôtes
  # disponibles sur un site (règle ADM-03).
  def search(query, limit: 10, site_settings: nil)
    return [] if !self.class.query_ok?(query) || query.to_s.strip.length > MAX_QUERY || group_dns.empty?

    guarded(-> { mirror_search(query.to_s.strip, limit * OVERFETCH) }) { @adapter.search_users(query.to_s.strip, limit: limit * OVERFETCH) }
            .select { |person| host?(person) && (site_settings.nil? || site_settings.host_allowed?(person.login)) }
            .first(limit).map { |person| to_host(person) }
  end

  # L'hôte de ce login, s'il appartient à l'entité ; nil sinon.
  def find(login)
    person = person(login)
    to_host(person) if person
  end

  # La personne de l'annuaire (Directory::Person) si elle est hôte de l'entité ; nil sinon.
  def person(login)
    return nil if login.to_s.strip.length > MAX_LOGIN

    person = guarded(-> { mirror_find(login.to_s.strip.downcase) }) { @adapter.find_user(login.to_s) }
    person if person && host?(person)
  end

  private

  # Coupe-circuit propre à l'annuaire ET à l'entité : la panne de l'annuaire d'une entité ne fait jamais basculer les
  # autres ; seules les pannes d'infrastructure (Unreachable) l'ouvrent, toute indisponibilité donne la copie locale.
  def circuit_key = "#{@adapter.circuit_key}:tenant:#{@tenant.public_id}"

  def guarded(fallback, &)
    Seuil::CircuitBreaker.call(circuit_key, errors: UNAVAILABLE, trip_on: UNREACHABLE, fallback: lambda { |why|
      @degraded = true
      Rails.logger.warn({ event: "directory.fallback", reason: why.to_s }.to_json) # jamais le terme recherché
      fallback.call
    }, &)
  end

  # Copie locale : collaborateurs de l'annuaire (source ldap) actifs, avec un rôle de cette entité déduit d'un groupe
  # d'hôtes. Recherche sur le nom ou le login (collation insensible à la casse et aux accents).
  def mirror_scope
    return User.none if group_dns.empty?

    user_ids = ActsAsTenant.with_tenant(@tenant) do
      RoleAssignment.where(source: "ad_group", ad_group_dn: group_dns).distinct.pluck(:user_id)
    end
    User.where(id: user_ids, source: "ldap", active: true)
  end

  def mirror_search(query, limit)
    needle = "%#{User.sanitize_sql_like(query)}%"
    mirror_scope.where("users.name LIKE :n OR users.login LIKE :n", n: needle).order(:name).limit(limit).map { |user| mirror_person(user) }
  end

  def mirror_find(login)
    user = mirror_scope.find_by(login: login)
    user && mirror_person(user)
  end

  # Personne reconstruite de la copie : ses groupes sont ceux de ses rôles dans CETTE entité seulement. Elle existe déjà
  # dans users : les appelants la retrouvent par `User.find_by(login:)` et ne la projettent jamais par DirectorySync
  # (qui retirerait ses rôles des autres entités).
  def mirror_person(user)
    groups = ActsAsTenant.with_tenant(@tenant) { RoleAssignment.where(user: user, source: "ad_group").pluck(:ad_group_dn) }
    Seuil::Adapters::Directory::Person.new(guid: user.ad_guid, login: user.login, name: user.name, email: user.email,
                                           department: user.department, groups: groups, active: user.active)
  end

  def host?(person)
    person.active && person.groups.intersect?(group_dns)
  end

  def group_dns
    @group_dns ||= ActsAsTenant.with_tenant(@tenant) { GroupRoleMapping.pluck(:group_dn) }
  end

  def to_host(person)
    Host.new(login: person.login, name: person.name, department: person.department)
  end
end
