# frozen_string_literal: true

# Chaque nuit (V2 point 18, revue de 09c653d7 g4) : purge les vidéos de consignes détachées (remplacées ou retirées) qui
# ne sont plus citées par AUCUNE version publiée conservée de la tablette (programmée, en service ou remplacée : le
# retour arrière republie une version remplacée). Tant qu'une version la cite, la vidéo est gardée. Une version annulée
# ne compte pas. Délai d'une heure : jamais un fichier en cours d'envoi. Job de maintenance sans entité, chaque entité
# sous sa propre portée ; compte seulement. Même verrou que publish! (recontrôle de 24b0d3e8).
class SafetyVideoSweepJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(now: Time.current)
    candidates = ActiveStorage::Blob.unattached.where(content_type: "video/mp4").where(created_at: ...(now - 1.hour)).pluck(:id)
    candidates.count { |id| sweep(id) }
  end

  private

  # Sous le verrou de publish! (lignes site_tenants, toutes, par id : publish! n'en prend qu'une, aucun interblocage) :
  # une publication en cours a fini et cite la vidéo, ou n'a pas commencé et ne la lira pas (elle est détachée). La
  # vidéo est relue SOUS le verrou : encore détachée, encore à aucune version.
  def sweep(id)
    ActiveStorage::Blob.transaction do
      SiteTenant.order(:id).lock.pluck(:id)
      blob = ActiveStorage::Blob.unattached.find_by(id: id)
      next false if blob.nil? || cited?(blob)

      blob.purge
      true
    end
  end

  def cited?(blob)
    Tenant.find_each.any? { |tenant| ActsAsTenant.with_tenant(tenant) { TextsPart.video_published?(blob) } }
  end
end
