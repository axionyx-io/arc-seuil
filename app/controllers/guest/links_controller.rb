# frozen_string_literal: true

module Guest
  # Point d'entrée d'un lien : coquille Vue avec le contexte minimal (NOT-04 : rien de sensible). Pour un lien de
  # signature (VIS-05), les règlements encore à signer par ce visiteur, rendus par SafeMarkdown dans sa langue.
  class LinksController < BaseController
    def show
      visit = current_link.visit
      @context = {
        purpose: current_link.purpose, expires_at: current_link.expires_at,
        tenant: { name: Current.tenant.name, colors: Current.tenant.colors, locales: Current.tenant.locales },
        # ADM-13 : langue du visiteur modifiable sur la page (gardée pour les envois suivants) si le lien le désigne.
        can_change_locale: current_participation.present?,
        visit: { scheduled_at: visit.scheduled_at, time_zone: visit.site.time_zone, site: visit.site.name, host: visit.host_user.name },
        policies: current_link.purpose == "sign" ? pending_policies(visit) : [],
        tasks: current_link.purpose == "sign" && current_link.visitor ? TaskList.present(TaskList.for(visit, current_link.visitor)) : [],
        questionnaire: questionnaire(visit),
        sms: sms_state(visit),
        # Signature à l'avance gardée par l'entité ? Sinon le lien « sign » ne sert qu'aux tâches (V2 point 7, VIS-11) : la
        # page en prend le titre et ne dit jamais « aucun règlement à signer ».
        presign: Current.tenant.policy_presign_enabled?,
        locale: I18n.locale
      }
    end

    private

    # Questionnaire de pré-visite (VIS-13) : champs, demandes de documents et ce qui est déjà répondu ou déposé.
    def questionnaire(visit)
      return nil unless current_link.purpose == "questionnaire" && current_link.visitor

      participation = visit.visit_visitors.find_by(visitor_id: current_link.visitor_id)
      participation && PreVisitQuestionnaire.new(participation).present(I18n.locale)
    end

    # Accord SMS (NOT-07) : choix actuel et numéro connu MASQUÉ (indicatif et deux derniers chiffres, jamais le numéro
    # entier).
    def sms_state(visit)
      return nil unless current_link.purpose == "sms" && current_link.visitor

      participation = visit.visit_visitors.find_by(visitor_id: current_link.visitor_id)
      phone_masked = Seuil::Adapters::Sms::PhoneNumber.masked(participation&.sms_number, Seuil::Adapters::Sms::PhoneNumber.allowed_codes(Current.tenant))
      # P5 (V2 point 9) : la page ne parle du rappel de la veille que s'il y en aura un.
      # Accord de cette visite OU accord durable du contact (donné à la tablette) : la page propose alors « Ne plus recevoir
      # de SMS », qui retire les deux (SMS-M1). Jamais le numéro du contact en clair.
      durable = SmsConsent.consented?(current_link.visitor)
      { opted_in: participation&.sms_opt_in == true || durable, durable: durable, phone_masked: phone_masked,
        reminder: participation.present? && ReminderStatus.planned?(participation) }
    end

    def pending_policies(visit)
      return [] if current_link.visitor.nil? || !Current.tenant.policy_presign_enabled? # V2 point 7 : tâches seules

      PolicySigning.pending(visit.site.site_tenant_for(Current.tenant), current_link.visitor).map do |policy|
        # ADM-13 : version de la langue du visiteur si elle existe, sinon celle affichée à sa place (mention visible).
        shown = policy.shown_locale(I18n.locale)
        { id: policy.public_id, version: policy.version, kind: policy.kind, title: policy.title(shown), html: policy.html(shown),
          locale: shown, fallback: shown != I18n.locale.to_s }
      end
    end
  end
end
