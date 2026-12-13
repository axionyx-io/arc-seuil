# frozen_string_literal: true

FactoryBot.define do
  factory :site do
    sequence(:name) { |n| "Site #{n}" }
    address { "Rue Fictive 1, 1000 Lausanne" }
    time_zone { "Europe/Zurich" }

    transient do
      tenants { [] }
    end

    after(:create) do |site, evaluator|
      evaluator.tenants.each_with_index do |tenant, i|
        create(:site_tenant, site: site, tenant: tenant, primary: i.zero?)
      end
    end
  end

  factory :site_tenant do
    site
    tenant
    primary { false }
  end
end
