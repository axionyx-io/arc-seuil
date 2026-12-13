# frozen_string_literal: true

module Guest
  # Langue choisie par le visiteur sur sa page (ADM-13) : gardée sur sa participation à cette visite et mémorisée sur son
  # contact ; les envois suivants (rappel, modification, annulation, Wi-Fi, SMS) la suivent. Par le jeton signé seul,
  # sans consommer le lien (réglage de présentation) ; journalisé sans donnée personnelle.
  class LocalesController < BaseController
    def create
      participation = current_participation
      return render(json: { error: "not_found" }, status: :not_found) if participation.nil?

      locale = VisitVisitor.supported_locale(params[:locale])
      unless locale && Current.tenant.locales.include?(locale)
        return render(json: { error: "invalid", fields: { "locale" => t("app.forms.invalid") } }, status: :unprocessable_content)
      end

      if participation.locale != locale
        ActiveRecord::Base.transaction do
          participation.update!(locale: locale)
          participation.visitor.remember_locale!(locale)
          Seuil::Audit.record("visit.visitor_locale", subject: current_link.visit, after: { "locale" => locale, "via" => "link" })
        end
      end
      render json: { locale: locale }
    end
  end
end
