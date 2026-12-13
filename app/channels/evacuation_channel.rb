# frozen_string_literal: true

# Appel nominal synchronisé entre points de rassemblement (URG-03) : signal « changed » sans donnée personnelle à chaque
# marquage, annulation ou fin ; les appareils relisent la liste par HTTP (mêmes autorisations). Abonnement : évacuation
# d'un site que l'entité de la session dessert, permission evacuation.manage, session valable ; droits revérifiés
# toutes les 60 s (session expirée, compte désactivé, rôle retiré → flux coupé, « revoked »).
class EvacuationChannel < ApplicationCable::Channel
  periodically :reauthorize!, every: 60.seconds

  def self.stream_name(evacuation) = "evacuation:#{evacuation.id}"

  def self.changed!(evacuation)
    ActionCable.server.broadcast(stream_name(evacuation), { type: "changed" })
  end

  def subscribed
    @evacuation = session_valid? && CrossTenant::Emergency.find(params[:evacuation].to_s, auth_context)
    return reject unless @evacuation

    stream_from self.class.stream_name(@evacuation)
  end

  private

  def reauthorize!
    return if @evacuation.nil?

    @auth_context = nil
    return if session_valid? && CrossTenant::Emergency.find(@evacuation.public_id, auth_context)

    stop_all_streams
    @evacuation = nil
    transmit({ type: "revoked" })
  end
end
