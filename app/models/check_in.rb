# frozen_string_literal: true

# Passage réel : arrivée et départ d'un visiteur sur un site, au kiosque ou au poste (REC-01/04).
class CheckIn < ApplicationRecord
  include TenantScoped
  include HasPublicId

  ORIGINS = %w[kiosk desk auto link].freeze

  encrypts :data
  # Identité DÉCLARÉE à la borne par une personne déjà venue (point 2 de la fiche V2) : la fiche n'est jamais écrite par
  # la borne ; ce passage porte ce que la personne a dit aujourd'hui, imprimé à la place de la fiche.
  encrypts :declared_company, :declared_job_title

  belongs_to :visit
  belongs_to :visitor
  belongs_to :site
  belongs_to :kiosk, optional: true
  # Version figée du parcours suivie à l'arrivée (V2 point 14, ADR-0032) ; jamais un brouillon. NULL avant E4.
  belongs_to :journey_version, optional: true

  # Entrée où le passage est enregistré (ADM-16) : celle du kiosque, sinon l'entrée par défaut du site (poste d'accueil).
  before_validation(on: :create) { self.entrance_key ||= kiosk&.entrance_key.presence || site&.default_entrance_key }
  has_one :badge, dependent: :destroy
  has_one :wifi_credential, dependent: :destroy
  has_many :signatures, dependent: :restrict_with_error # ajout seul (KIO-05)
  has_many :roll_call_marks, dependent: :destroy
  has_one_attached :photo

  validates :arrived_at, presence: true
  validates :declared_salutation, inclusion: { in: %w[ms mr] }, allow_nil: true

  # Fiche désignée par le jeton « déjà venu » PRÉSENTÉ à la borne, gardé ou retiré (point 2 de la fiche V2, B1) : en
  # mémoire seulement, le temps de l'arrivée, pour que la liste de surveillance compare aussi cette fiche.
  attr_accessor :presented_card

  # Entreprise, fonction, civilité de CE passage : déclarées à la borne, sinon celles de la fiche.
  def shown_company = declared_company.presence || visitor&.company
  def shown_job_title = declared_job_title.presence || visitor&.job_title
  def shown_salutation = declared_salutation.presence || visitor&.salutation
  validates :origin, inclusion: { in: ORIGINS }
  # V2-13 : numéro du badge remis par l'accueil (BadgeNumber, décision d'Axionyx du 03/12 04h05).
  # Seulement quand le numéro CHANGE : un ancien numéro hors règle déjà en base ne
  # bloque jamais un départ ni un autre enregistrement du passage.
  validates :badge_number, length: { maximum: BadgeNumber::MAX_LENGTH }, format: { with: BadgeNumber::FORMAT }, allow_nil: true,
                           if: :badge_number_changed?
  validate :left_after_arrival
  # Une version figée, du type de la visite (e4).
  validate do
    next unless journey_version

    errors.add(:journey_version, :invalid) unless journey_version.frozen_version? && journey_version.visitor_type_id == visit&.visitor_type_id
  end

  scope :present, -> { where(left_at: nil) }

  def present?
    left_at.nil?
  end

  # Réponses aux champs personnalisés du formulaire (ADM-05), stockées chiffrées en JSON.
  def answers
    parsed = data.present? ? JSON.parse(data) : {}
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end

  def answers=(values)
    self.data = values.to_h.to_json
  end

  # Lieu d'attente d'une arrivée (ADM-16), SEULE règle pour tout ce qui l'affiche (récapitulatif du kiosque, e-mail et
  # message Teams à l'hôte) : celui de l'entrée de la borne s'il est renseigné, sinon celui du site pour l'entité
  # (audit de recette du 17/11 : le récapitulatif ignorait l'entrée, l'e-mail non).
  # V2 point 18 (revue de b039526e, T-B1) : version PUBLIÉE (part « texts » : lieux par entrée et du site).
  def waiting_area(locale = I18n.locale)
    site_tenant = site.site_tenant_for(tenant)
    return site.entrance_waiting_area(entrance_key, locale) if site_tenant.nil?

    TextsPart.waiting_area(site_tenant, entrance_key, locale)
  end

  # Même lieu d'attente en HTML de notre rendu serveur assaini (V2 point 15) ; nil sans entité rattachée au site.
  def waiting_area_html(locale = I18n.locale)
    site_tenant = site.site_tenant_for(tenant)
    site_tenant && TextsPart.waiting_area_rendered(site_tenant, entrance_key, locale)[1]
  end

  # Même lieu d'attente pour une phrase d'e-mail (rendu d'e-mail en ligne, assaini) : avis d'arrivée à l'hôte.
  def waiting_area_email_html(locale = I18n.locale)
    site_tenant = site.site_tenant_for(tenant)
    site_tenant && TextsPart.waiting_area_rendered(site_tenant, entrance_key, locale)[2]
  end

  private

  def left_after_arrival
    errors.add(:left_at, :invalid) if left_at.present? && arrived_at.present? && left_at < arrived_at
  end
end
