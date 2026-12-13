# frozen_string_literal: true

# Publication ou retrait d'une annonce intranet (INT-05), sous la portée de l'entité de la visite ; reprise si
# l'intranet ne répond pas.
class IntranetSyncJob < ApplicationJob
  queue_as :default

  retry_on Seuil::Adapters::Intranet::Base::Unavailable, wait: :polynomially_longer, attempts: 8 do |job, error|
    Seuil::Audit.record("intranet.failed", subject: job.arguments.first, after: { "reason" => error.class.name.demodulize, "final" => true })
  end

  # Erreur définitive (redirection refusée, refus de l'intranet) : abandonnée mais journalisée dans l'audit, visible
  # par l'administrateur ; l'état intranet_published_at est conservé, la prochaine modification retentera.
  def perform(visit)
    IntranetAnnouncements.sync!(visit)
  rescue Seuil::Adapters::Intranet::Base::Unavailable
    raise
  rescue Seuil::Adapters::Intranet::Base::Error => e
    Seuil::Audit.record("intranet.failed", subject: visit, after: { "reason" => e.class.name.demodulize, "final" => true })
  end
end
