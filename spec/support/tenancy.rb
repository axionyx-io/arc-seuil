# frozen_string_literal: true

# Aides de portée par entité pour les tests (ADR-0003).
#   with_tenant(acme) { ... }          exécute un bloc sous une entité
#   RSpec.describe X, tenant: :acme    (metadata) pose Current.tenant pour tout le groupe
module TenancyHelpers
  def with_tenant(tenant, &)
    ActsAsTenant.with_tenant(tenant, &)
  end

  def without_tenant(&)
    ActsAsTenant.without_tenant(&)
  end
end

RSpec.configure do |config|
  config.include TenancyHelpers

  config.before(:suite) do
    ActsAsTenant.test_tenant = nil
  end

  config.after do
    ActsAsTenant.current_tenant = nil
    ActsAsTenant.test_tenant = nil
    Current.reset
  end
end
