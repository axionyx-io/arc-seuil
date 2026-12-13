# frozen_string_literal: true

# Contexte de l'entité (ADM-01, ordre d'Axionyx du 28/11) : signal « changed » sans contenu vers
# toutes les sessions ouvertes sur l'entité quand son nom change ; la barre du haut relit le contexte par HTTP
# (GET /app/context). Toute session valide de l'entité s'abonne, jamais celle d'une autre. Droits revérifiés toutes les
# 60 s (session expirée, compte désactivé, entité changée).
class TenantChannel < ApplicationCable::Channel
  periodically :reauthorize!, every: 60.seconds

  def self.stream_name(tenant) = "tenant:#{tenant.id}"

  def self.changed!(tenant)
    ActionCable.server.broadcast(stream_name(tenant), { type: "changed" })
  end

  def subscribed
    return reject unless allowed?

    @tenant = current_session.tenant
    stream_from self.class.stream_name(@tenant)
  end

  private

  # Paramètre « tenant » : l'entité de la session, jamais une autre.
  def allowed?
    session_valid? && current_session.tenant.public_id == params[:tenant].to_s
  end

  def reauthorize!
    return if @tenant.nil?
    return if allowed? && current_session.tenant_id == @tenant.id

    stop_all_streams
    @tenant = nil
    transmit({ type: "revoked" })
  end
end
