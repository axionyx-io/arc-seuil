# frozen_string_literal: true

FactoryBot.define do
  factory :user do
    sequence(:login) { |n| "user#{n}" }
    sequence(:name) { |n| "Utilisatrice #{n}" }
    sequence(:email) { |n| "user#{n}@acme.example" }
    department { "Accueil" }
    source { "ldap" }
    sequence(:ad_guid) { SecureRandom.uuid }
    active { true }

    trait :local do
      source { "local" }
      ad_guid { nil }
      password { "mot-de-passe-de-secours-123" }
    end

    trait :inactive do
      active { false }
    end
  end
end
