# frozen_string_literal: true

# Alerte à l'hôte si son visiteur n'a pas pointé sa sortie à l'heure prévue (REC-09), sous la portée de l'entité :
# passage encore ouvert dont la fin prévue de la visite, plus la marge réglée par site (30 min par défaut), est passée.
# Une seule alerte par passage (overstay_alerted_at posé sous condition avant l'envoi, relâché si l'envoi lève) ; aucune si le visiteur est parti
# entre-temps (accueil, borne, départ automatique du soir REC-08) ; désactivable par site. Objet sans nom (NOT-04).
# Heure prévue (décisions du 13/11, revues de la vague 2) :
# - visite SANS rendez-vous (Visit#announced? faux) : aucune heure prévue, donc jamais d'alerte ; la durée de 60 min
#   posée par walk_in! n'est pas une fin prévue ;
# - arrivée APRÈS la fin prévue : la fin prévue devient l'arrivée plus la durée prévue de la visite (sinon l'hôte serait
#   alerté dans les 5 minutes suivant l'arrivée).
module OverstayAlert
  module_function

  def run!(now: Time.current)
    tenant = ActsAsTenant.current_tenant
    settings = SiteTenant.where(tenant_id: tenant.id).to_h { |site_tenant| [ site_tenant.site_id, site_tenant.site_settings ] }
    CheckIn.present.where(overstay_alerted_at: nil).includes(visit: :host_user).find_each.count do |check_in|
      site_settings = settings[check_in.site_id]
      next false unless site_settings&.overstay_alert && check_in.visit.announced?
      next false if expected_end(check_in) + site_settings.overstay_margin_min.minutes > now
      recipients = check_in.visit.host_user ? NotificationPreference.arrival_emails(check_in.visit.host_user) : []
      next false if recipients.empty?
      next false unless CheckIn.where(id: check_in.id, overstay_alerted_at: nil, left_at: nil).update_all(overstay_alerted_at: now) == 1 # rubocop:disable Rails/SkipsModelValidations

      sent = 0
      begin
        recipients.each do |email| # hôte et son assistant (NOT-05)
          Notifier.email(mailer: "HostMailer", action: "visitor_overstay", to: email, locale: tenant.default_locale,
                         visit: check_in.visit, params: { check_in: check_in })
          sent += 1
        end
      rescue StandardError => e
        # Revue vis14_rec09 (LOW) : un envoi qui lève ne perd pas l'alerte (drapeau relâché si rien n'est parti, reprise
        # à la passe suivante) et n'interrompt pas la passe pour les autres passages. Journal sans donnée personnelle.
        # Envoi partiel (l'hôte prévenu, l'assistant non) : l'alerte reste close, sans nouvel envoi à l'hôte ; l'échec de
        # l'assistant est tracé par sa ligne « failed » (Notifier.enqueue!) ou par ce journal (revue review_13c7101).
        Rails.logger.error({ event: "overstay_alert.failed", check_in: check_in.public_id, sent: sent, error: e.class.name }.to_json)
        next false if sent.zero? && CheckIn.where(id: check_in.id).update_all(overstay_alerted_at: nil) # rubocop:disable Rails/SkipsModelValidations
      end
      Seuil::Audit.record("check_in.overstay_alerted", subject: check_in)
      true
    end
  end

  # Fin prévue du passage : celle de la visite, ou, pour une arrivée après cette fin, l'arrivée plus la durée prévue.
  def expected_end(check_in)
    visit = check_in.visit
    check_in.arrived_at > visit.ends_at ? check_in.arrived_at + visit.duration_min.minutes : visit.ends_at
  end
end
