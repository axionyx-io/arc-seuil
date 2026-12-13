# frozen_string_literal: true

FactoryBot.define do
  factory :tenant do
    sequence(:name) { |n| "Entité #{n}" }
    sequence(:slug) { |n| "entite-#{n}" }
    locales { %w[fr de en] }
    default_locale { "fr" }
    colors { { "primary" => "#123456" } }
    # V2-13 : une entité de la fabrique est une entité EXISTANTE (badge Exos, comportement d'avant la V2) ; une entité
    # créée sans réglage naît en mode « numéro » (spec/models/tenant_badge_mode_default_spec.rb).
    badge_mode { "exos" }

    trait :acme do
      name { "Acme SA" }
      slug { "acme" }
    end

    trait :globex do
      name { "Globex SA" }
      slug { "globex" }
    end
  end
end
