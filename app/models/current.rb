# frozen_string_literal: true

# Contexte de la requête courante : entité, acteur (utilisateur, kiosque ou jeton d'API), traçabilité.
class Current < ActiveSupport::CurrentAttributes
  attribute :tenant, :user, :session, :kiosk, :api_token, :visit_link
  # Aperçu du parcours kiosque (ADM-08) : aucune écriture ne doit sortir de la requête.
  attribute :preview
  # Enregistrement sans contact (KIO-14) : session du téléphone qui fait le parcours au nom du kiosque.
  attribute :kiosk_remote
  # Version de la tablette que le visiteur a vue (en-tête X-Seuil-Release, point 18 de la V2) : identifiant public,
  # vérifié par KioskPublication.release_for (effective, ou précédente depuis moins de 30 min).
  attribute :kiosk_release
  attribute :request_id, :ip, :user_agent

  resets { ActsAsTenant.current_tenant = nil }

  def tenant=(tenant)
    super
    ActsAsTenant.current_tenant = tenant
  end

  # L'acteur au sens du journal d'audit : ce qui agit, quel que soit l'espace.
  def actor
    user || kiosk || api_token || visit_link
  end

  def preview?
    preview.present?
  end
end
