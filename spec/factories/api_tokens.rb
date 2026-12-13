# frozen_string_literal: true

FactoryBot.define do
  factory :api_token do
    tenant { ActsAsTenant.current_tenant }
    sequence(:name) { |n| "Intégration #{n}" }
    token_digest { ApiToken.digest_token(ApiToken.generate_token) }
    scopes { %w[read] }
  end
end
