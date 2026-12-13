# frozen_string_literal: true

# Pointage d'un employé sur un site (OPT-02), sous la portée de l'entité, au kiosque (QR personnel) ou depuis le
# back-office. Conditions : le site a activé la présence des employés pour l'entité ; l'employé est actif et membre de
# l'entité ; au kiosque, le QR est signé pour l'entité choisie, n'est ni révoqué ni échu.
#
# Sécurité des personnes (G5 du 13/11, revue secu_faf4b3b, MEDIUM-1) : dans le doute, l'employé RESTE sur la liste
# d'urgence. Le QR est un titre au porteur ; il ne fait donc JAMAIS partir quelqu'un sans confirmation explicite :
# - lire le QR n'écrit rien (`lookup_by_qr!`) ; il enregistre seulement une ARRIVÉE (`arrive_by_qr!`) ;
# - un départ par QR exige un second appel explicite (« Je pars » à l'écran, `leave_by_qr!`) et il est refusé
#   moins de MIN_STAY après l'arrivée (double passage) et pendant toute évacuation ouverte du site ;
# - un départ depuis le back-office est aussi refusé pendant une évacuation ouverte ;
# - tout départ par QR et tout départ refusé sont journalisés (sans nom : site, présence, motif).
# Une présence ouverte compte 24 heures glissantes (employé de nuit) ; au-delà, elle est close à cette échéance.
class EmployeeCheckIn
  class Refused < StandardError; end

  # Départ refusé : l'employé reste présent ; `reason` : too_soon, evacuation.
  class LeaveRefused < StandardError
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super("départ refusé : #{reason}")
    end
  end

  MIN_STAY = 5.minutes

  Result = Data.define(:presence, :state)
  Lookup = Data.define(:user, :presence, :leave_refusal)

  def initialize(site:, tenant: ActsAsTenant.current_tenant, now: nil)
    @site = site
    @tenant = tenant
    @fixed_now = now # horloge imposée par l'appelant (tâche, spec) ; sinon l'heure est relue APRÈS le verrou
    @now = now || Time.current
  end

  # Paramètre d'ENTITÉ (V2-1, décision Q1 : coupé par défaut) ET réglage du site.
  def self.enabled?(site, tenant)
    tenant&.employee_presence_enabled == true && site.site_tenant_for(tenant)&.site_settings&.employee_presence == true
  end

  # Lecture du QR, sans aucune écriture : employé, présence du jour, et motif qui interdirait un départ maintenant.
  def lookup_by_qr!(token)
    user = user_for_qr!(token)
    guard!(user)
    presence = today_open(user, lock: false)
    Lookup.new(user: user, presence: presence, leave_refusal: presence && leave_refusal(presence))
  end

  def arrive_by_qr!(token)
    arrive!(user_for_qr!(token), origin: "kiosk")
  end

  # Départ confirmé à l'écran (« Je pars ») après lookup ; LeaveRefused si trop tôt ou pendant une évacuation.
  def leave_by_qr!(token)
    leave!(user_for_qr!(token), origin: "kiosk")
  end

  def arrive!(user, origin: "app")
    guard!(user)
    EmployeePresence.transaction do
      serialize!(user)
      close_stale!(user)
      current = today_open(user)
      next Result.new(presence: current, state: "arrived") if current

      Result.new(presence: EmployeePresence.create!(site: @site, user: user, arrived_at: @now, origin: origin), state: "arrived")
    end
  rescue ActiveRecord::RecordNotUnique
    # Index unique de la présence ouverte : une arrivée simultanée l'a déjà ouverte ; elle
    # est rendue telle quelle, jamais une erreur au kiosque. Journal sans donnée personnelle.
    Rails.logger.warn({ event: "employee_presence.duplicate_avoided", site: @site.public_id }.to_json)
    Result.new(presence: EmployeePresence.open.where(site: @site, user: user).order(:arrived_at).last, state: "arrived")
  end

  def leave!(user, origin: "app")
    guard!(user)
    refused = nil
    result = EmployeePresence.transaction do
      serialize!(user)
      close_stale!(user)
      current = today_open(user)
      next Result.new(presence: nil, state: "left") if current.nil?

      refused = leave_refusal(current, origin: origin)
      if refused
        # Journalisé, puis refusé APRÈS la transaction (une exception l'annulerait, journal compris).
        Seuil::Audit.record("employee_presence.leave_refused", subject: @site,
                                                              after: { "presence" => current.public_id, "origin" => origin, "reason" => refused })
        next Result.new(presence: current, state: "present")
      end
      current.update!(left_at: @now)
      Seuil::Audit.record("employee_presence.left", subject: @site, after: { "presence" => current.public_id, "origin" => origin }) if origin == "kiosk"
      Result.new(presence: current, state: "left")
    end
    raise LeaveRefused, refused if refused

    result
  end

  def present?(user)
    today_open(user, lock: false).present?
  end

  def today_open(user, lock: true)
    scope = EmployeePresence.counting(@site, @now).open.where(user: user).order(:arrived_at)
    (lock ? scope.lock : scope).last
  end

  private

  # Motif qui interdit un départ : évacuation ouverte du site (toute origine) ; arrivée trop récente (QR seulement).
  def leave_refusal(presence, origin: "kiosk")
    return "evacuation" if CrossTenant::Emergency.ongoing(@site)
    return "too_soon" if origin == "kiosk" && presence.arrived_at > @now - MIN_STAY

    nil
  end

  def user_for_qr!(token)
    payload = QrToken.verify!(token, :employee)
    raise QrToken::Rejected, "tenant" unless payload.tenant_public_id == @tenant.public_id

    code = EmployeeQrCode.find_by(public_id: payload.public_id)
    raise QrToken::Rejected, "revoked" unless code&.active?

    code.user
  end

  # Un seul pointage à la fois par employé (revue review_opt02_audit, ligne 135 de review_LOW_OUVERTS) : sans présence
  # ouverte, rien n'était verrouillé, et deux arrivées simultanées (double appui, kiosque et poste en même temps)
  # créaient DEUX présences ouvertes (deux fois sur la liste d'urgence, un départ n'en fermait qu'une). Verrou de la
  # ligne de l'utilisateur, tenu jusqu'à la fin de la transaction ; la seconde arrivée trouve alors la première.
  # L'heure est relue une fois le verrou obtenu (revue review_opt02_audit, cause du rouge de la tête (e')) : figée à la
  # construction, elle précédait la présence ouverte par le fil servi avant, que today_open (arrivées jusqu'à @now) ne
  # voyait donc pas.
  def serialize!(user)
    User.lock.find(user.id)
    @now = Time.current unless @fixed_now
  end

  def guard!(user)
    raise Refused, "disabled" unless self.class.enabled?(@site, @tenant)
    raise Refused, "not_member" unless NotificationPreference.member?(user)
  end

  # Présences ouvertes de plus de 24 heures (oubli de pointer) : closes à cette échéance, à la nouvelle arrivée.
  def close_stale!(user)
    EmployeePresence.open.where(site: @site, user: user, arrived_at: ...(@now - EmployeePresence::OPEN_WINDOW)).find_each do |presence|
      presence.update!(left_at: presence.arrived_at + EmployeePresence::OPEN_WINDOW)
    end
  end
end
