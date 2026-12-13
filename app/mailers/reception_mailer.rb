# frozen_string_literal: true

# Rapport à la réception du départ automatique du soir (REC-08) : nombre de visiteurs partis automatiquement sur un
# site, sans nom ni entreprise (NOT-04) ; le détail se lit au registre d'Arc Seuil (départs marqués « automatique »).
class ReceptionMailer < ApplicationMailer
  def auto_departures
    @tenant = params[:tenant]
    @site = params[:site]
    @count = params[:count].to_i
    @day = Date.iso8601(params[:day].to_s)
    @registry_url = "#{app_root_url}#/registry"
    mail(subject: t(".subject", site: @site.name))
  end
end
