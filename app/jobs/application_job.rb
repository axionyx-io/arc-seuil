# frozen_string_literal: true

# Tous les jobs portent l'entité courante (ActsAsTenant::ActiveJobExtensions, greffé par la gem sur
# ActiveJob::Base : la sérialise à la mise en file, la restaure à l'exécution) et refusent d'être mis
# en file sans entité, sauf déclaration explicite `tenant_optional!` (maintenance globale) — ADR-0012.
class ApplicationJob < ActiveJob::Base
  class TenantRequired < StandardError; end

  retry_on ActiveRecord::Deadlocked
  discard_on ActiveJob::DeserializationError

  class_attribute :tenant_optional, instance_writer: false, default: false

  def self.tenant_optional!
    self.tenant_optional = true
  end

  before_enqueue do |job|
    next if job.class.tenant_optional || ActsAsTenant.current_tenant.present?

    raise TenantRequired, "#{job.class.name} mis en file sans entité courante (SECU-04)"
  end
end
