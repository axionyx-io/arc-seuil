# frozen_string_literal: true

# Version publiée de la tablette (V2-18) : instantané minimal valide, numéro suivant pour l'entité et le site.
FactoryBot.define do
  factory :kiosk_release do
    site
    state { "published" }
    publish_at { Time.current }
    snapshot { { "schema" => KioskRelease::SCHEMA, "parts" => {} } }
    number { (KioskRelease.where(site: site).maximum(:number) || 0) + 1 }
  end
end
