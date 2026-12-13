# frozen_string_literal: true

FactoryBot.define do
  factory :role do
    tenant { nil }
    sequence(:key) { |n| "role_#{n}" }
    name_i18n { { "fr" => "Rôle", "de" => "Rolle", "en" => "Role" } }
    permissions { [ Seuil::Permissions::VISITS_READ_OWN ] }

    Seuil::Permissions::BUILT_IN_ROLES.each_key do |role_key|
      trait role_key.to_sym do
        initialize_with { Role.built_in.find_or_initialize_by(key: role_key) }
        key { role_key }
        name_i18n { Seuil::Permissions::BUILT_IN_ROLE_NAMES.fetch(role_key) }
        permissions { Seuil::Permissions::BUILT_IN_ROLES.fetch(role_key) }
      end
    end
  end

  factory :role_assignment do
    tenant { ActsAsTenant.current_tenant }
    user
    role { association :role, :host }
    source { "manual" }
  end
end
