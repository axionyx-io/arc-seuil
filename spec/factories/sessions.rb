# frozen_string_literal: true

FactoryBot.define do
  factory :session do
    user
    token_digest { Session.digest_token(Session.generate_token) }
    expires_at { 1.hour.from_now }
  end
end
