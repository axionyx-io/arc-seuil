# frozen_string_literal: true

# Profil visiteur réutilisable (VIS-10) : carnet privé (owner_user) ou partagé. Tous les champs
# personnels sont chiffrés (SECU-01) ; recherche par name_normalized (SearchableByName).
class Visitor < ApplicationRecord
  include TenantScoped
  include HasPublicId
  include SearchableByName

  encrypts :first_name, :last_name, :company, :job_title, :email, :phone, :custom_fields
  encrypts :last_name_normalized, :company_normalized, deterministic: true, downcase: true

  # Civilité (V2-4) : liste fermée, ou vide ; jamais devinée d'après le prénom.
  SALUTATIONS = %w[ms mr].freeze
  # Empreinte du courriel (V2-2, V2-3) : clé dérivée de secret_key_base, aucun nouveau secret.
  EMAIL_DIGEST_KEY = "seuil-visitor-email-digest"

  belongs_to :owner_user, class_name: "User", optional: true
  # Point 2 de la fiche V2 : fiche créée par la borne, gardée après « Appliquer » parce qu'elle a un historique.
  belongs_to :possible_duplicate_of, class_name: "Visitor", optional: true
  has_many :visit_visitors, dependent: :destroy
  has_many :visits, through: :visit_visitors
  has_many :check_ins, dependent: :destroy
  has_many :signatures, dependent: :restrict_with_error # ajout seul (KIO-05) ; purge de conservation au lot 3
  has_one_attached :photo
  # Jetons de recherche par début de mot (VIS-10) ; aussi supprimés en base avec la fiche.
  has_many :search_tokens, class_name: "VisitorSearchToken", dependent: :delete_all

  # Empreinte tenue à jour avec le courriel (effacée avec lui : anonymisation, effacement RGPD-04).
  before_save { self.email_digest = self.class.email_digest_for(email) if will_save_change_to_email? || (email.present? && email_digest.nil?) }
  after_save :rebuild_search_tokens, if: -> { saved_change_to_name_normalized? || saved_change_to_company_normalized? }

  validates :last_name, presence: true, length: { maximum: 120 }
  validates :first_name, length: { maximum: 120 }
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :salutation, inclusion: { in: SALUTATIONS }, allow_blank: true
  normalizes :salutation, with: ->(value) { value.to_s.strip.presence }
  # ADM-13 : langue mémorisée du contact (proposée par défaut à la visite suivante).
  validates :locale, inclusion: { in: Tenant::SUPPORTED_LOCALES }, allow_nil: true

  # Carnet d'adresses et recherche de contacts (VIS-10) : jamais une fiche anonymisée (RetentionPurge, contrôle
  # qualité du 28/11), gardée en base pour la preuve de signature seulement.
  scope :listed, -> { where(anonymized_at: nil) }
  scope :shared, -> { where(owner_user_id: nil) }
  scope :owned_by, ->(user) { where(owner_user_id: user.id) }

  # Recherche du carnet par début de mot (VIS-10, ordre d'Axionyx du 28/11, lot C), dans la portée
  # de la relation (carnet de l'acteur) : chaque mot saisi commence un mot du nom, du prénom ou de l'entreprise, sans
  # accent ni majuscule ; il faut un mot de 3 lettres au moins (sinon : égalité stricte seule, comme avant). Les fiches
  # candidates sont trouvées en SQL par le jeton chiffré des 3 premières lettres de ce mot (VisitorSearchToken, ADR-0005),
  # puis seules elles sont déchiffrées et comparées en mémoire ; au plus PREFIX_CANDIDATES (les plus récentes) :
  # au-delà, `truncated` dit de préciser la saisie. Les fiches trouvées par égalité stricte (search) s'y ajoutent
  # toujours. Rend [relation, truncated].
  PREFIX_CANDIDATES = 1000

  def self.search_prefix(query)
    words = normalize_name(query).split
    exact = search(query)
    lead = words.find { |word| word.length >= VisitorSearchToken::LENGTH }
    return [ exact, false ] if lead.nil?

    scope = all
    ids = VisitorSearchToken.where(token: lead[0, VisitorSearchToken::LENGTH], visitor_id: scope.select(:id))
                            .order(visitor_id: :desc).limit(PREFIX_CANDIDATES + 1).pluck(:visitor_id)
    truncated = ids.size > PREFIX_CANDIDATES
    matched = scope.where(id: ids.first(PREFIX_CANDIDATES)).select(:id, :name_normalized, :company_normalized).to_a.select do |visitor|
      name_words = "#{visitor.name_normalized} #{visitor.company_normalized}".split
      words.all? { |word| name_words.any? { |name| name.start_with?(word) } }
    end
    [ scope.where(id: matched.map(&:id) + exact.pluck(:id)), truncated ]
  end

  # Recherche stricte (VIS-10, RGPD) : égalité, après normalisation, avec le nom de famille, le nom complet (dans un
  # ordre ou l'autre) ou l'entreprise.
  def self.search(query)
    return all if query.to_s.strip.empty?

    words = normalize_name(query)
    return none if words.empty? # saisie sans lettre ni chiffre : rien, jamais tout le carnet (lot du 11/12)

    # Ordre inverse par mot normalisé (comme avant) et par mot saisi (noms CJK écrits sans espace : « 小明 王 » = « 王小明 »).
    reversed = [ words.split.reverse.join(" "), normalize_name(*query.to_s.split.reverse) ]
    where(last_name_normalized: words).or(where(name_normalized: [ words, *reversed ].uniq)).or(where(company_normalized: words))
  end

  # Rapprochement prudent dans le carnet partagé de l'entité (KIO-04, KIO-05) : même nom normalisé, et même
  # e-mail s'il est saisi, sinon même entreprise ; à défaut, nil (un nouveau profil sera créé). Les champs étant
  # chiffrés, la comparaison fine se fait en mémoire sur les quelques homonymes.
  # Correspondance forte (relecture b09) : même nom normalisé ET même e-mail. Seule elle peut dispenser un
  # visiteur sans rendez-vous de signer à nouveau ; un homonyme de la même entreprise ne dispense jamais.
  def self.match_strong(identity)
    identity = identity.to_h.stringify_keys
    email = identity["email"].to_s.strip.downcase.presence
    return nil if email.nil?

    shared.with_name(identity["last_name"], identity["first_name"]).to_a.find { |v| v.email.to_s.downcase == email }
  end

  # Empreinte HMAC-SHA256 du courriel normalisé (casse et espaces ignorés), ou nil : seule voie de recherche d'une fiche
  # par e-mail au kiosque (KioskIdentification), le courriel restant chiffré de façon non déterministe.
  def self.email_digest_for(email)
    normalized = email.to_s.strip.downcase
    return nil if normalized.empty?

    OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key(EMAIL_DIGEST_KEY, 32), normalized)
  end

  def self.match_shared(identity)
    match_in(shared, identity)
  end

  # Même rapprochement dans un carnet donné (partagé, ou privé d'un hôte, VIS-10).
  def self.match_in(scope, identity)
    identity = identity.to_h.stringify_keys
    candidates = scope.with_name(identity["last_name"], identity["first_name"]).to_a
    email = identity["email"].to_s.strip.downcase.presence
    return candidates.find { |v| v.email.to_s.downcase == email } if email

    candidates.find { |v| v.company.to_s.strip.casecmp?(identity["company"].to_s.strip) }
  end

  def rebuild_search_tokens
    VisitorSearchToken.rebuild!(self)
  end
  private :rebuild_search_tokens

  # ADM-13 : langue mémorisée pour la visite suivante ; une fiche ancienne qui ne passerait plus les validations n'empêche
  # jamais de garder la langue (rappels du modèle exécutés).
  def remember_locale!(locale)
    return if locale.blank? || self.locale == locale.to_s

    self.locale = locale.to_s
    save!(validate: false)
  end

  def full_name
    [ first_name, last_name ].compact_blank.join(" ")
  end

  # Anonymisé par la purge ou l'effacement (RetentionPurge, ADR-0025 A.2) : nom « — », rien d'autre ; marqué par
  # anonymized_at (fiches antérieures marquées par la migration 20261128210000).
  def anonymized? = anonymized_at.present?

  # Nom masqué pour le kiosque (KIO-09, plan L1-2) : deux premières lettres du prénom et du nom, « Ma… Cu… » ;
  # une seule pour une partie de 3 lettres au plus, sinon « Li » ou « Wu » serait affiché en entier (relecture b08).
  def masked_name
    self.class.mask(first_name, last_name)
  end

  def masked_company
    self.class.mask(company)
  end

  def self.mask(*parts)
    parts.map { |part| part.to_s.strip }.compact_blank.map { |part| "#{part.first(part.length <= 3 ? 1 : 2)}…" }.join(" ")
  end
end
