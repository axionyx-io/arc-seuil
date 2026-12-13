# frozen_string_literal: true

module Guest
  # Accord SMS du visiteur (NOT-07), par le lien de son invitation : il donne ou retire LUI-MÊME son accord pour recevoir
  # le rappel de la veille et l'accès Wi-Fi par SMS, au numéro qu'il indique (E.164, indicatif permis par l'entité),
  # gardé pour cette visite seulement (visit_visitors.sms_phone, chiffré) ; le profil du carnet reste tel quel. Jamais pour une visite de groupe. Journalisé sans le numéro.
  class SmsConsentsController < BaseController
    def create
      return render(json: { error: "not_found" }, status: :not_found) unless current_link.purpose == "sms" && current_link.visitor
      return render(json: { error: "not_found" }, status: :not_found) if current_link.visit.visitor_type.group_visit

      participation = current_link.visit.visit_visitors.find_by!(visitor_id: current_link.visitor_id)
      consent = ActiveModel::Type::Boolean.new.cast(params[:consent]) == true
      number = consent ? Seuil::Adapters::Sms::PhoneNumber.sendable(params[:phone], Current.tenant) : nil
      if consent && number.nil?
        return render(json: { error: "invalid", fields: { "phone" => t("guest.sms.invalid_phone") } }, status: :unprocessable_content)
      end

      ActiveRecord::Base.transaction do
        current_link.consume!
        # Numéro gardé sur CETTE participation : le profil du carnet n'est jamais modifié par un lien (revue dc94be0, LOW).
        participation.update!({ sms_opt_in: consent, sms_phone: number, sms_phone_source: number && "link" }.merge(consent ? {} : { sms_wifi_consent: false }))
        # « Ne plus recevoir de SMS » : retire aussi l'accord DURABLE du contact (rappels des visites suivantes, donné à la
        # tablette) et les accords de ses autres visites à venir (décision d'Axionyx 21h03, SMS-M1) ; journalisé ci-dessous.
        SmsConsent.withdraw!(current_link.visitor, via: "link", subject: current_link.visit, audit: false) unless consent
        Seuil::Audit.record("visit.sms_consent", subject: current_link.visit, after: { "consent" => consent, "via" => "link" })
      end
      # Numéro enregistré rappelé au visiteur, masqué : le lien peut être consommé, la page ne le
      # relira pas.
      masked = Seuil::Adapters::Sms::PhoneNumber.masked(number, Seuil::Adapters::Sms::PhoneNumber.allowed_codes(Current.tenant))
      render json: { consent: consent, phone_masked: masked }.compact, status: :created
    rescue ActiveRecord::RecordInvalid
      render json: { error: "gone" }, status: :gone
    end
  end
end
