# frozen_string_literal: true

module Guest
  # Pages publiques du visiteur /visit/:token (signature à l'avance, questionnaire, annulation) par
  # lien signé (SECU-09, ADR-0019). Aucune session : le lien EST l'authentification, et il porte
  # l'entité.
  class BaseController < ApplicationController
    layout "guest"

    # En-têtes posés AVANT l'authentification : la page « lien expiré » (410) et les POST en bénéficient aussi.
    before_action :protect_link_in_responses
    before_action :authenticate_link!
    before_action :use_visitor_locale


    helper_method :current_link

    private

    def current_link
      Current.visit_link
    end

    def protect_link_in_responses
      response.headers["Referrer-Policy"] = "no-referrer"
      response.headers["Cache-Control"] = "no-store"
    end

    def authenticate_link!
      link = VisitLink.redeem(params[:token])
      return render_gone_link if link.nil? || !link_still_offered?(link)

      Current.visit_link = link
      Current.tenant = link.tenant
    end

    # ADM-13 : la page s'ouvre dans la langue GARDÉE pour ce visiteur (VisitVisitor#visitor_locale), sauf langue
    # explicite dans l'adresse (lien de l'e-mail, choix fait sur la page).
    def use_visitor_locale
      return if VisitVisitor.supported_locale(params[:locale])

      locale = current_participation&.visitor_locale
      I18n.locale = locale if locale
    end

    # Réglages de l'entité changés depuis l'envoi (V2 points 7-8, Q7) : installation interne, plus aucun lien public ;
    # signature à l'avance coupée, plus de lien « sign ». L'ancien lien répond comme un lien expiré (410), sans rien dire.
    def link_still_offered?(link)
      tenant = link.tenant
      return false unless tenant.external_links?
      return true unless link.purpose == "sign" && !tenant.policy_presign_enabled?

      # Signature à l'avance coupée : le lien « sign » ne vaut plus que pour des tâches à confirmer (VIS-11, M2).
      ActsAsTenant.with_tenant(tenant) { VisitorLinks.tasks_pending?(link.visit, link.visitor) }
    end

    def current_participation
      return nil if current_link&.visitor_id.nil?

      @current_participation ||= current_link.visit.visit_visitors.find_by(visitor_id: current_link.visitor_id)
    end

    # Lien remplacé par celui d'un e-mail plus récent (CI finale du 28/11) : « utilisez le lien de votre dernier e-mail
    # de <entité> », dans la langue gardée du visiteur (ADM-13) ; rien d'autre (ni nom, ni date). Sinon : page habituelle.
    def render_gone_link
      # Page pour tout navigateur (Accept « */* » compris, aperçu de lien d'un client de messagerie) ; jamais pour un appel
      # JSON de la page visiteur, qui garde sa réponse.
      replaced = request.format.json? ? nil : VisitLink.replaced(params[:token])
      return render("guest/links/expired", status: :gone) if replaced.nil?

      ActsAsTenant.with_tenant(replaced.tenant) do
        participation = VisitVisitor.find_by(visit_id: replaced.visit_id, visitor_id: replaced.visitor_id)
        @tenant_name = replaced.tenant.name
        I18n.with_locale(participation&.visitor_locale || replaced.tenant.default_locale) do
          render("guest/links/replaced", status: :gone)
        end
      end
    end
  end
end
