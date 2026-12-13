# frozen_string_literal: true

# Panne SIMULÉE d'une intégration, instance de démonstration seulement (simulation démo, consigne d'Axionyx du 27/11 :
# « tout ce qu'on ne peut pas faire pour l'instant, on le simule »). L'administrateur coupe, depuis l'écran
# Intégrations, le contrôle d'accès simulé (INT-02, REC-05/06) ou la messagerie (INT-03) de SON entité : les émissions de
# badge tombent dans la file de reprise existante (BadgeLifecycle, 1 à 60 min, alerte de la réception) et les e-mails
# restent en attente ; présents et liste d'urgence restent servis (DISP-02 : ils n'appellent aucun adaptateur).
# « Rétablir » relance aussitôt la reprise des badges ; les e-mails retenus repartent à leur prochain essai (≤ 30 s).
#
# Garde : Seuil::Demo.simulations_allowed? (SEUIL_DEMO_MODE=1 ET entités fictives seulement), relue à CHAQUE usage —
# une panne restée inscrite dans les réglages n'a plus aucun effet hors démonstration. La panne du contrôle d'accès ne
# touche qu'un adaptateur simulé (factice ou connecteur pointé sur le simulateur), jamais un système réel.
module DemoOutage
  DOMAINS = %w[access_control messaging].freeze
  SETTINGS_KEY = "demo_outages"
  # Erreur consignée sur un e-mail retenu par la panne simulée (écran « Envois ») ; relance courte, sans compter dans
  # les relances d'une vraie panne.
  MESSAGING_ERROR = "DemoOutage"
  MESSAGING_POLL = 30.seconds

  class Refused < StandardError; end

  module_function

  def allowed? = Seuil::Demo.simulations_allowed?

  def active?(domain, tenant: ActsAsTenant.current_tenant)
    return false if tenant.nil? || !DOMAINS.include?(domain.to_s) || !allowed?

    # Relu en base : l'entité du job ou de la requête peut avoir été chargée avant l'interrupteur.
    Tenant.where(id: tenant.id).pick(:settings).to_h.dig(SETTINGS_KEY, domain.to_s) == true
  end

  def state(tenant) = DOMAINS.index_with { |domain| active?(domain, tenant: tenant) }

  # Coupe (down = true) ou rétablit ; au rétablissement du contrôle d'accès, reprise immédiate des badges en échec.
  # Rend le nombre de badges remis en file.
  def set!(tenant, domain, down:)
    raise Refused, "hors démonstration" unless allowed?
    raise ArgumentError, "domaine inconnu" unless DOMAINS.include?(domain.to_s)

    tenant.with_lock do
      outages = tenant.settings.to_h.fetch(SETTINGS_KEY, {}).merge(domain.to_s => down)
      tenant.update!(settings: tenant.settings.to_h.merge(SETTINGS_KEY => outages))
    end
    Seuil::Audit.record(down ? "demo.outage_started" : "demo.outage_ended", subject: tenant, after: { "domain" => domain.to_s, "simulated" => true })
    !down && domain.to_s == "access_control" ? BadgeLifecycle.resume_now! : 0
  end

  # Contrôle d'accès en panne simulée pour ce badge : seulement sur un adaptateur simulé.
  def access_control_down?(badge, adapter)
    adapter.simulated? && active?(:access_control, tenant: badge.tenant)
  end

  # E-mails retenus par la panne simulée de la messagerie (entité courante).
  def queued_emails = Notification.where(channel: "email", status: "queued", error: MESSAGING_ERROR).count
end
