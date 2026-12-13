# frozen_string_literal: true

# Photo du visiteur au kiosque (KIO-11, RGPD-03) : activée par entité (désactivée par défaut) ; consentement explicite
# gardé sur le passage (heure et empreinte du texte affiché). « requires_photo » (type de visiteur, jamais utilisé)
# disparaît : la photo ne peut pas être exigée, le consentement est libre et un refus ne bloque pas l'arrivée.
class AddPhotoConsent < ActiveRecord::Migration[8.1]
  def change
    add_column :tenants, :photo_enabled, :boolean, null: false, default: false
    add_column :check_ins, :photo_consent_at, :datetime
    add_column :check_ins, :photo_consent_sha256, :string, limit: 64
    remove_column :visitor_types, :requires_photo, :boolean, null: false, default: false
  end
end
