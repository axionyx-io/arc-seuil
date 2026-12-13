# frozen_string_literal: true

FactoryBot.define do
  factory :sso_provider do
    tenant { ActsAsTenant.current_tenant }
    issuer { "https://login.#{SecureRandom.hex(3)}-idp.example/#{SecureRandom.uuid}/v2.0" }
    sequence(:client_id) { |n| "seuil-client-#{n}" }
    client_secret { "secret" }
    enabled { false }
  end

  factory :sso_domain do
    tenant { ActsAsTenant.current_tenant }
    sso_provider { SsoProvider.find_by(tenant: tenant) || association(:sso_provider, tenant: tenant) }
    sequence(:domain) { |n| "domain-#{n}.example" }
  end

  factory :sso_identity do
    tenant { ActsAsTenant.current_tenant }
    sso_provider { SsoProvider.find_by(tenant: tenant) || association(:sso_provider, tenant: tenant) }
    user { association :user, source: "sso", ad_guid: nil }
    subject_digest { SsoIdentity.digest(sso_provider.issuer, "sub-#{SecureRandom.hex(4)}") }
  end
end
