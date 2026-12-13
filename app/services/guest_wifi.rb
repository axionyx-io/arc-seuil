# frozen_string_literal: true

# Wi-Fi invité à l'arrivée (NOT-03, INT-04), sous la portée de l'entité du passage :
# - seulement si le site a le Wi-Fi invité actif, si le type l'autorise (send_wifi) et jamais pour un groupe ;
# - identifiant demandé en job (WifiCredentialJob) : un adaptateur en panne n'empêche jamais l'arrivée ;
# - remise par SMS si le visiteur l'a choisi (NOT-07), sinon par e-mail au visiteur qui a une adresse (QR WIFI:), sinon à l'écran du kiosque pendant le récapitulatif
#   ou de la réception (Q-L2-4) ; jamais de mot de passe dans un journal, une réponse d'API ou l'audit ;
# - révocation au départ quand le système le permet (DailyPassphrase ne le peut pas : limite affichée) ;
#   suppression 24 h après la fin de validité (WifiPurgeJob).
module GuestWifi
  PURGE_AFTER = 24.hours

  module_function

  def eligible?(check_in)
    visit = check_in.visit
    visit.visitor_type.send_wifi && !visit.visitor_type.group_visit && visit.participants_count == 1 && enabled?(check_in)
  end

  def enabled?(check_in)
    site_tenant(check_in)&.site_settings&.wifi_enabled == true
  end

  # SMS si le visiteur l'a choisi pour cette visite (NOT-07 : participation, numéro valide, quota SMS du jour) ; sinon
  # e-mail si le visiteur a une adresse et que le quota Wi-Fi du jour le permet ; sinon écran (G5 PC2).
  def delivery_for(check_in)
    return "sms" if sms?(check_in)

    check_in.visitor.email.present? && Notifier.quota_available?(kind: :wifi) ? "email" : "screen"
  end

  def sms?(check_in)
    participation = VisitVisitor.find_by(visit_id: check_in.visit_id, visitor_id: check_in.visitor_id)
    participation&.sms_wifi_consent? == true && Notifier.sms_quota_available? &&
      Seuil::Adapters.deliverable?(:sms, tenant: check_in.tenant) &&
      Seuil::Adapters::Sms::PhoneNumber.sendable(participation.sms_number, check_in.tenant).present?
  end

  # Numéro de l'accord SMS de cette visite (NOT-07), sinon celui du profil.
  def sms_number(check_in)
    VisitVisitor.find_by(visit_id: check_in.visit_id, visitor_id: check_in.visitor_id)&.sms_number || check_in.visitor.phone
  end

  def adapter(check_in)
    Seuil::Adapters.for(:wifi, tenant: check_in.tenant, site_tenant: site_tenant(check_in))
  end

  # Ce que le récapitulatif peut annoncer tout de suite (KIO-06) : rien pour une simulation (jamais de faux envoi).
  # … ni quand l'adaptateur sait déjà qu'il ne remettra rien (phrase du jour non saisie, G5 PC2) : pas de promesse
  # au récapitulatif qu'aucun identifiant ne suivra.
  def announcement(check_in)
    return nil unless eligible?(check_in)

    wifi = adapter(check_in)
    return nil if wifi.simulated?
    return nil if wifi.respond_to?(:current?) && !wifi.current?

    delivery = delivery_for(check_in)
    # SMS simulé (instance de démonstration) : la borne dit « simulé », jamais « envoyé par SMS » (audit neutre du 26/11).
    return delivery unless delivery == "sms"

    # Démonstration, SMS remis par e-mail (refonte visuelle 27/11, point 18) : « par SMS », avec la phrase de démonstration.
    return "sms_demo_email" if Seuil::Adapters.demo_email_sms?(tenant: check_in.tenant)

    Seuil::Adapters.name_for(:sms, tenant: check_in.tenant) == "fake" ? "sms_simulated" : delivery
  end

  def after_arrival!(check_in)
    WifiCredentialJob.perform_later(check_in) if eligible?(check_in)
  end

  def after_departure!(check_in)
    WifiRevokeJob.perform_later(check_in) if WifiCredential.where(check_in: check_in, revoked_at: nil).exists?
  end

  # Exécuté par WifiCredentialJob : un seul identifiant par passage.
  def issue!(check_in)
    return check_in.wifi_credential if check_in.wifi_credential
    return nil unless check_in.left_at.nil? && eligible?(check_in)

    wifi = adapter(check_in)
    valid_until = [ check_in.visit.ends_at, check_in.arrived_at + 1.hour ].max
    credential = wifi.create_guest(label: "visitor-#{check_in.public_id.first(8)}", valid_from: check_in.arrived_at, valid_until: valid_until)
    record = WifiCredential.create!(check_in: check_in, external_id: credential.external_id, adapter: wifi.label, ssid: credential.ssid,
                                    username: credential.username, password: credential.password, valid_from: credential.valid_from,
                                    valid_until: credential.valid_until, delivery: delivery_for(check_in), auth: credential.auth)
    Seuil::Audit.record("wifi.issued", subject: check_in, after: { "adapter" => wifi.label, "delivery" => record.delivery })
    send_email!(record) if record.delivery == "email"
    send_sms!(record) if record.delivery == "sms"
    record
  end

  # Réémission de l'accès d'un visiteur encore sur site (recalage du jeu de démonstration, DemoDateShift ; décision
  # d'Axionyx du 28/11 13h13) : un nouvel accès est demandé à l'adaptateur (phrase du jour en cours, ou contrôleur), le
  # précédent est retiré du contrôleur s'il le permet, le MÊME identifiant du passage est mis à jour (un seul par passage)
  # et l'e-mail repart par le chemin normal (send_email!). Seulement pour un accès remis par e-mail.
  def reissue!(check_in)
    record = WifiCredential.find_by(check_in: check_in, revoked_at: nil, delivery: "email")
    return nil unless record && check_in.left_at.nil?

    wifi = adapter(check_in)
    wifi.revoke_guest(record.external_id) if wifi.revocable?
    valid_until = [ check_in.visit.ends_at, check_in.arrived_at + 1.hour, Time.current + 1.hour ].max
    credential = wifi.create_guest(label: "visitor-#{check_in.public_id.first(8)}", valid_from: check_in.arrived_at, valid_until: valid_until)
    record.update!(external_id: credential.external_id, adapter: wifi.label, ssid: credential.ssid, username: credential.username,
                   password: credential.password, valid_from: credential.valid_from, valid_until: credential.valid_until,
                   auth: credential.auth, sent_at: nil)
    Seuil::Audit.record("wifi.issued", subject: check_in, after: { "adapter" => wifi.label, "delivery" => record.delivery, "reissued" => true })
    send_email!(record)
    record
  end

  # SMS (NOT-07) : réseau, code et échéance ; quota atteint entre l'annonce et l'envoi → écran, comme pour l'e-mail.
  def send_sms!(record)
    check_in = record.check_in
    Notifier.sms(template: "sms.wifi", to: sms_number(check_in), locale: visitor_locale(check_in), visit: check_in.visit,
                 params: { wifi_credential: record })
    record.update!(sent_at: Time.current)
  rescue Notifier::QuotaReached
    record.update!(delivery: "screen")
    Seuil::Audit.record("wifi.failed", subject: check_in, after: { "reason" => "quota" })
  end

  # Langue du visiteur : celle de son invitation, ou du parcours à la borne pour un visiteur sans rendez-vous
  # (Visit#invitation_locale), sinon celle de l'entité (audit neutre du 26/11).
  # ADM-13 : d'abord la langue gardée sur sa participation à cette visite.
  def visitor_locale(check_in)
    participation = VisitVisitor.find_by(visit_id: check_in.visit_id, visitor_id: check_in.visitor_id)
    return participation.visitor_locale if participation

    check_in.visit.invitation_locale.presence || check_in.tenant.default_locale
  end

  # Quota atteint entre l'annonce et l'envoi : l'accès passe à l'écran (kiosque, réception) au lieu de mourir en
  # silence, et l'échec est journalisé (G5 PC2).
  def send_email!(record)
    check_in = record.check_in
    Notifier.email(mailer: "VisitorMailer", action: "wifi", to: check_in.visitor.email, locale: visitor_locale(check_in),
                   visit: check_in.visit, params: { wifi_credential: record })
    record.update!(sent_at: Time.current)
  rescue Notifier::QuotaReached
    record.update!(delivery: "screen")
    Seuil::Audit.record("wifi.failed", subject: check_in, after: { "reason" => "quota" })
  end

  def revoke!(check_in)
    record = WifiCredential.find_by(check_in: check_in, revoked_at: nil)
    return nil if record.nil?

    wifi = adapter(check_in)
    revoked = wifi.revocable? ? wifi.revoke_guest(record.external_id) : false
    record.update!(revoked_at: Time.current)
    Seuil::Audit.record("wifi.revoked", subject: check_in, after: { "adapter" => record.adapter, "effective" => revoked })
    record
  end

  # Identifiant affichable à l'écran (Q-L2-4) : remise « screen », encore valable, passage ouvert ; jamais après un
  # envoi par e-mail.
  def displayable(check_in)
    record = check_in.wifi_credential
    record if record && record.delivery == "screen" && record.usable? && check_in.left_at.nil?
  end

  def display_json(record)
    { ssid: record.ssid, password: record.password, auth: record.auth, qr: QrImage.data_uri(record.qr_payload), valid_until: record.valid_until }
  end

  def site_tenant(check_in)
    check_in.site.site_tenant_for(check_in.tenant)
  end
end
