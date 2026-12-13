# frozen_string_literal: true

# Brouillon de mise en page de la tablette (V2-17) : document de départ valide.
FactoryBot.define do
  factory :kiosk_layout do
    site
    document { KioskLayoutDocument.build }
  end
end
