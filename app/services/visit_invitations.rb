# frozen_string_literal: true

# Invitations d'une visite (VIS-03, NOT-02) : une par participation encore attendue ayant une adresse, dans la langue
# du visiteur (ADM-13) ; quota quotidien commun (Notifier, tout ou rien). Partagé par la création (VisitsController),
# le renvoi et l'approbation (VIS-16). Retourne les notifications.
module VisitInvitations
  module_function

  # ADM-13 : chaque invitation part dans la langue de SA participation (VisitVisitor#visitor_locale) ; `locale` ne force
  # la langue que pour un appel qui la donne explicitement.
  def deliver!(visit, locale: nil)
    forced = VisitVisitor.supported_locale(locale)
    recipients = visit.visit_visitors.includes(:visitor).where.not(status: "cancelled").select { |vv| vv.visitor.email.present? }
    Notifier.ensure_quota!(recipients.size)
    recipients.map do |vv|
      Notifier.email(mailer: "VisitorMailer", action: "invitation", to: vv.visitor.email, locale: forced || vv.visitor_locale, visit: visit,
                     params: { visit_visitor: vv })
    end
  end

  # Après une approbation (VIS-16) : invitation pour une visite jamais annoncée ; « Visite modifiée » (VIS-08 : .ics de
  # même UID, SEQUENCE en cours, nouveau QR et liens réémis) pour une visite déjà annoncée puis modifiée (Axionyx 28/11
  # 20h06). L'annonce est relevée AVANT l'approbation par l'appelant.
  def deliver_after_approval!(visit, announced:)
    return deliver!(visit) unless announced

    recipients = visit.visit_visitors.includes(:visitor).where.not(status: "cancelled").select { |vv| vv.visitor.email.present? }
    Notifier.ensure_quota!(recipients.size)
    recipients.map do |vv|
      Notifier.email(mailer: "VisitorMailer", action: "updated", to: vv.visitor.email, locale: vv.visitor_locale, visit: visit, # ADM-13
                     params: { visit_visitor: vv, calendar: [] })
    end
  end
end
