# frozen_string_literal: true

# SMS de l'instance de démonstration remis par e-mail (refonte visuelle 27/11, point 18 ; ADR-0028, addendum) : l'objet
# « SMS (démonstration) — <début du texte> », la phrase de démonstration, le numéro prévu (masqué), l'heure dans le fuseau
# du site et le TEXTE EXACT du SMS (liste blanche SmsText, NOT-04). La notification est relue sous la portée de l'entité
# de l'e-mail : celle d'une autre entité est introuvable. Rien d'autre (ni nom, ni adresse, ni téléphone du visiteur).
class DemoSmsMailer < ApplicationMailer
  def sms
    @sms = Notification.where(channel: "sms").find(params.fetch(:sms_notification).id)
    raise ActiveRecord::RecordNotFound, "SMS sans texte de démonstration" if @sms.demo_body.blank?

    @text = DemoSms.text(@sms)
    mail(subject: DemoSms.subject(@sms))
  end
end
