# frozen_string_literal: true

module App
  # Ma présence (OPT-02), pour le collaborateur connecté : sites de l'entité où la présence des employés est activée et
  # son état du jour sur chacun, pointage d'arrivée et de départ. V2-1 (Axionyx 02/12, décisions Q1 et M4 d'Axionyx) :
  # seulement si l'ENTITÉ l'a activée (coupée par défaut) ; plus de pointage au kiosque, donc plus de QR personnel (les
  # QR déjà émis restent en base, plus rien ne les lit ni ne les montre). Les pointages ne sont pas journalisés (donnée
  # RH à purge courte) ; ils alimentent la liste d'urgence et l'appel nominal.
  class EmployeePresenceController < BaseController
    before_action { authorize :employee_presence, :show? }

    def show
      sites = current_tenant.sites.order(:name).select { |site| EmployeeCheckIn.enabled?(site, current_tenant) }
      response.headers["Cache-Control"] = "no-store"
      render json: { sites: sites.map { |site| site_json(site) } }
    end

    def arrive
      checker(find_site).arrive!(current_user)
      render json: { site: site_json(find_site) }
    rescue EmployeeCheckIn::Refused
      raise ActiveRecord::RecordNotFound
    end

    # Refusé pendant une évacuation ouverte du site (G5 du 13/11) : l'employé reste sur la liste d'urgence.
    def leave
      checker(find_site).leave!(current_user)
      render json: { site: site_json(find_site) }
    rescue EmployeeCheckIn::Refused
      raise ActiveRecord::RecordNotFound
    rescue EmployeeCheckIn::LeaveRefused => e
      render json: { error: "leave_refused", reason: e.reason, details: [ t("app.employee_presence.leave_refused.#{e.reason}") ] },
             status: :unprocessable_content
    end

    private

    def find_site
      @find_site ||= current_tenant.sites.find_by_public_id!(params.expect(:site))
    end

    def checker(site) = EmployeeCheckIn.new(site: site, tenant: current_tenant)

    def site_json(site)
      { public_id: site.public_id, name: site.name, present: checker(site).present?(current_user) }
    end
  end
end
