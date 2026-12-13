# frozen_string_literal: true

# Relance du destinataire d'un colis non retiré (OPT-01), sous la portée de l'entité : colis « à retirer » dont le
# dernier avis (réception ou relance) date d'au moins le délai réglé par site (24 h par défaut, 0 = aucune relance),
# au plus Parcel::MAX_REMINDERS fois. La relance est réservée sous condition (reminders_count inchangé) avant l'envoi :
# deux exécutions concurrentes ne relancent jamais deux fois. Aucune relance pour un colis remis ou rendu.
module ParcelReminder
  module_function

  def run!(now: Time.current)
    tenant = ActsAsTenant.current_tenant
    delays = SiteTenant.where(tenant_id: tenant.id).to_h { |site_tenant| [ site_tenant.site_id, site_tenant.site_settings.parcel_reminder_hours ] }
    Parcel.awaiting.where(reminders_count: ...Parcel::MAX_REMINDERS).includes(:recipient_user, :site).find_each.count do |parcel|
      hours = delays[parcel.site_id].to_i
      next false unless hours.positive?

      last = parcel.last_reminded_at || parcel.notified_at || parcel.received_at
      next false if last + hours.hours > now
      next false unless reserve(parcel, now)

      begin
        sent = ParcelDesk.notify!(parcel, "parcel_reminder")
      rescue StandardError => e
        # Revue de 4c96cdb (LOW), comme 13c7101 pour les relances de visite : la relance réservée est rendue et la passe
        # continue pour les colis suivants ; journal sans donnée personnelle.
        release(parcel)
        Rails.logger.error({ event: "parcel.reminder_failed", parcel: parcel.public_id, error: e.class.name }.to_json)
        next false
      end
      Seuil::Audit.record("parcel.reminded", actor: "parcels", subject: parcel,
                                             after: { "reminder" => parcel.reminders_count + 1, "recipients" => sent })
      true
    end
  end

  def release(parcel)
    Parcel.where(id: parcel.id, reminders_count: parcel.reminders_count + 1)
          .update_all([ "reminders_count = reminders_count - 1, last_reminded_at = ?", parcel.last_reminded_at ]) # rubocop:disable Rails/SkipsModelValidations
  end

  def reserve(parcel, now)
    scope = Parcel.where(id: parcel.id, status: "awaiting", reminders_count: parcel.reminders_count)
    scope.update_all([ "reminders_count = reminders_count + 1, last_reminded_at = ?, updated_at = ?", now, now ]) == 1 # rubocop:disable Rails/SkipsModelValidations
  end
end
