# frozen_string_literal: true

# Relève de la boîte des invitations (INT-11, VIS-15), toutes les 5 minutes : job global (la boîte est commune à
# l'installation), chaque message routé vers l'entité de son organisateur par CrossTenant::InvitationMailbox, puis rangé.
# Boîte non configurée : rien. Boîte injoignable : nouvel essai à la relève suivante.
class InboundInvitationsJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform
    address = Seuil.config.dig(:invitations, :address).to_s
    return if address.blank?

    mailbox = Seuil::Adapters.for(:mailbox)
    outcomes = Hash.new(0)
    mailbox.unread.each do |ref, raw|
      result = InboundInvitations.ingest!(raw, mailbox_address: address)
      outcomes[result.is_a?(Symbol) ? result.to_s : "proposed"] += 1
      mailbox.archive(ref)
    end
    Rails.logger.info({ event: "invitations.polled", outcomes: outcomes }.to_json) if outcomes.any?
    outcomes
  rescue Seuil::Adapters::Mailbox::Base::Unavailable => e
    Rails.logger.warn({ event: "invitations.unavailable", error: e.message }.to_json)
    {}
  end
end
