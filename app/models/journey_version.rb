# frozen_string_literal: true

# Version du parcours du kiosque d'un type de visiteur (V2 point 14, ADR-0032) : un brouillon modifiable par type
# (frozen_at NULL, un seul, garanti par la base) et des versions figées numérotées 1, 2… qui ne changent ni ne
# s'effacent plus (trigger journey_versions_no_update / _no_delete). Aucun état « programmé » : KioskRelease, seul
# planificateur, fige la part « journeys » et dit quelle version est servie (contrat du jumeau et de la publication, G1).
class JourneyVersion < ApplicationRecord
  include TenantScoped
  include HasPublicId

  # Document figé refusé par le validateur : errors = [{ key: "journey.errors.…", details: {…} }].
  class Invalid < StandardError
    attr_reader :errors

    def initialize(errors)
      @errors = errors
      super("journey: #{errors.map { |error| error[:key] }.join(", ")}")
    end
  end

  # Ni clé étrangère ni dépendance : une version figée survit au type supprimé et au compte supprimé (preuve du parcours).
  belongs_to :visitor_type, optional: true
  belongs_to :author, class_name: "User", optional: true

  scope :drafts, -> { where(frozen_at: nil) }
  scope :frozen_versions, -> { where.not(frozen_at: nil) }

  validates :visitor_type_id, presence: true
  validate :document_bounded
  before_validation { self.sha256 = self.class.digest(document) if document.is_a?(Hash) }

  # Empreinte du JSON canonique (clés triées à tous les niveaux).
  def self.digest(document) = Digest::SHA256.hexdigest(JSON.generate(canonical(document)))

  def self.canonical(value)
    case value
    # Clés symboles ou textes ramenées au texte ; une valeur false ou nil reste distincte d'une clé absente (e1).
    when Hash then value.to_h { |key, item| [ key.to_s, canonical(item) ] }.sort.to_h
    when Array then value.map { |item| canonical(item) }
    else value
    end
  end

  # Écran actuel du type (flow, flow_rules) : son brouillon suit chaque modification enregistrée (E-M1 a, jusqu'au
  # retrait de ce bloc de l'écran du type, E6). Les versions figées ne bougent pas ; rien n'est publié par là.
  def self.sync_legacy_draft!(visitor_type)
    document = Journey::Legacy.from(visitor_type)
    draft = drafts.find_by(visitor_type_id: visitor_type.id)
    return draft if draft&.sha256 == digest(document)

    draft ? draft.update!(document: document) : create!(visitor_type: visitor_type, tenant_id: visitor_type.tenant_id, document: document)
  rescue ActiveRecord::RecordNotUnique # créé au même instant par une autre requête
    drafts.find_by!(visitor_type_id: visitor_type.id).update!(document: document)
  end

  # Document du brouillon du type tel que draft_for le rendrait, SANS rien écrire (aperçus : Journey::Part.preview,
  # modèle appliqué).
  def self.current_document(visitor_type)
    drafts.find_by(visitor_type_id: visitor_type.id)&.document ||
      latest_frozen_for(visitor_type)&.document ||
      Journey::Legacy.from(visitor_type)
  end

  # Écrans du document, dans l'ordre des nœuds (aperçus).
  def self.steps_of(document)
    Array(document.is_a?(Hash) ? document["nodes"] : nil).filter_map { |node| node["step"] if node.is_a?(Hash) && node["kind"] == "step" }
  end

  def self.latest_frozen_for(visitor_type) = frozen_versions.where(visitor_type_id: visitor_type.id).order(number: :desc).first

  # Le brouillon du type ; créé au besoin depuis la dernière version figée, ou depuis le parcours en liste du type
  # (règles qui peuvent encore s'appliquer seulement, Journey::Legacy.usable_rules).
  def self.draft_for(visitor_type)
    drafts.find_by(visitor_type_id: visitor_type.id) || begin
      document = latest_frozen_for(visitor_type)&.document || Journey::Legacy.from(visitor_type)
      create!(visitor_type: visitor_type, document: document)
    end
  rescue ActiveRecord::RecordNotUnique # créé au même instant par une autre requête
    drafts.find_by!(visitor_type_id: visitor_type.id)
  end

  def frozen_version? = frozen_at_in_database.present?

  # Une version figée est en lecture seule (le trigger le garantit aussi en base).
  def readonly? = super || (persisted? && frozen_version?)

  def save_draft!(document, author: nil)
    raise ActiveRecord::ReadOnlyRecord, "journey version #{public_id} is frozen" if frozen_version?

    update!(document: document, author: author || self.author)
    Seuil::Audit.record("journey.draft_saved", subject: self, after: { "visitor_type" => visitor_type&.public_id, "body_sha256" => sha256 })
    self
  end

  # Fige le brouillon en version suivante, s'il est jouable (validateur, avec les champs du type). Rend la version.
  def freeze!(author: nil)
    raise ActiveRecord::ReadOnlyRecord, "journey version #{public_id} is frozen" if frozen_version?

    transaction do
      VisitorType.lock.find(visitor_type_id) # numérotation sans course entre deux fixations du même type
      # Verrou de la ligne du brouillon (relue) AVANT validation et empreinte : un enregistrement concurrent ne peut
      # pas glisser un document non validé entre les deux (e2).
      lock!
      raise ActiveRecord::ReadOnlyRecord, "journey version #{public_id} is frozen" if frozen_version?

      errors_found = Journey::Validator.new(document, fields: Journey::Validator.fields_for(visitor_type)).errors
      raise Invalid, errors_found if errors_found.any?

      number = self.class.where(visitor_type_id: visitor_type_id).maximum(:number).to_i + 1
      update!(number: number, frozen_at: Time.current, author: author || self.author)
      Seuil::Audit.record("journey.version_frozen", subject: self,
                                                    after: { "visitor_type" => visitor_type.public_id, "version" => number, "body_sha256" => sha256 })
    end
    self
  end

  private

  def document_bounded
    return errors.add(:document, :invalid) unless document.is_a?(Hash)

    errors.add(:document, :too_long) if Journey::Validator.bytes(document) > Journey::Validator::MAX_DOCUMENT_BYTES
  end
end
