# frozen_string_literal: true

# Départ d'un visiteur au kiosque (KIO-07) à partir d'un jeton de sortie (QR du récapitulatif ou de l'e-mail au
# lot 1, de l'étiquette au lot 2 ; ou résultat de la recherche des présents) : signature et finalité :departure,
# échéance, entité choisie, site de la tablette, passage encore ouvert. Refus neutre, motif journalisé
# (kiosk.qr_rejected), jamais la charge. Sous la portée de l'entité choisie.
class KioskDeparture
  attr_reader :check_in

  def initialize(site:, tenant:, token: nil)
    @site = site
    @tenant = tenant
    @token = token
  end

  def leave!
    payload = QrToken.verify!(@token, :departure)
    raise QrToken::Rejected, "tenant" unless payload.tenant_public_id == @tenant.public_id

    ActiveRecord::Base.transaction do
      @check_in = CheckIn.lock.find_by(public_id: payload.public_id)
      raise QrToken::Rejected, "unknown" if @check_in.nil?
      raise QrToken::Rejected, "site" unless @check_in.site_id == @site.id
      raise QrToken::Rejected, "used" unless @check_in.present?

      ArrivalRecorder.depart!(@check_in, origin: "kiosk")
    end
    self
  rescue QrToken::Rejected => e
    Seuil::Audit.record("kiosk.qr_rejected", subject: @site, after: { "reason" => e.reason, "purpose" => "departure" })
    raise
  end
end
