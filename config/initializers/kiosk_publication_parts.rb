# frozen_string_literal: true

# Parts de la publication de la tablette (ADR-0031) déclarées par ce lot : une ligne par part. Les lots 14 (journeys)
# et 15 (texts) ajoutent la leur dans leur propre initializer.
Rails.application.config.to_prepare do
  KioskPublication.register(:appearance, KioskParts::Appearance)
end
