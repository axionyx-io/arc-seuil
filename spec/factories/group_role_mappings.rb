# frozen_string_literal: true

FactoryBot.define do
  factory :group_role_mapping do
    tenant { ActsAsTenant.current_tenant }
    role { association :role, :host }
    sequence(:group_dn) { |n| "cn=group-#{n},ou=groups,dc=example" }
  end
end
