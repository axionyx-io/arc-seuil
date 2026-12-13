# frozen_string_literal: true

FactoryBot.define do
  factory :audit_event do
    tenant { ActsAsTenant.current_tenant }
    action { "settings.changed" }
    occurred_at { Time.current }
    digest { "0" * 64 }
  end
end
