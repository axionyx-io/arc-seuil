# frozen_string_literal: true

module App
  # Registre papier de secours d'un site (DISP-04) : PDF vierge à imprimer d'avance (procédure dans
  # docs/utilisateur/secours-papier.md). Qui lit le registre du site (admin, réception, sécurité) ; langue au choix
  # parmi celles de l'entité. Aucune donnée personnelle : ni export ni journal d'audit.
  class PaperRegistersController < BaseController
    def show
      authorize :registry, :show?
      site = current_tenant.sites.find_by!(public_id: params.require(:site).to_s)
      locale = current_tenant.locales.include?(params[:locale].to_s) ? params[:locale].to_s : I18n.locale.to_s
      days = RetentionRule.find_by(data_type: "visits")&.days || RetentionRule::DEFAULTS.fetch("visits")
      pdf = I18n.with_locale(locale) { PaperRegisterPdf.new(site: site, tenant: current_tenant, retention_days: days).render }
      send_data pdf, filename: "registre-secours-#{site.public_id.first(8)}-#{locale}.pdf", type: "application/pdf", disposition: "inline"
    end
  end
end
