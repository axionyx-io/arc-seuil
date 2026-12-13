# frozen_string_literal: true

FactoryBot.define do
  factory :kiosk do
    site
    sequence(:name) { |n| "Tablette #{n}" }

    trait :activated do
      activated_at { Time.current }
      device_token_digest { Kiosk.digest_token(Kiosk.generate_token) }
      last_seen_at { Time.current }
    end
  end
end
