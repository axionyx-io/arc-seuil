# frozen_string_literal: true

module App
  # Coquille de l'application Vue du back-office (étape 10) ; expose le contexte en attributs data.
  class HomeController < BaseController
    skip_after_action :verify_authorized


    # Relecture du contexte par la barre du haut (ADM-01) : après le signal de TenantChannel ou au
    # retour sur l'onglet. Le nom de l'entité de la SESSION seulement, sans donnée personnelle, jamais mis en cache.
    def context
      response.headers["Cache-Control"] = "no-store"
      render json: { tenant: { name: current_tenant.name, public_id: current_tenant.public_id } }
    end

    def show
      @context = { user: { name: current_user.name, login: current_user.login },
                   tenant: { name: current_tenant.name, public_id: current_tenant.public_id },
                   permissions: pundit_user.permissions, locale: I18n.locale,
                   approver: VisitApproval.approver_somewhere?(pundit_user), # VIS-16 : menu « Approbations »
                   # VIS-16 : compteur « à approuver » de la barre du haut, même sans adresse e-mail.
                   approvals_pending: VisitApproval.pending_for(current_user).size,
                   # ADM-01 : « Changer d'entité » au menu pour qui a un rôle dans plusieurs (audit neutre du 26/11).
                   several_tenants: CrossTenant::Authentication.tenants_for(current_user).limit(2).count > 1,
                   # Fuseau des heures sans site propre (Envois, Journal…) : celui du site par défaut de l'entité, jamais celui
                   # du navigateur (relecture d'Axionyx du 28/11 : « 00:11 » affiché pour 01h11 à Zurich).
                   time_zone: current_tenant.default_site&.time_zone || "Europe/Zurich",
                   # Exemple de la donnée « site » de l'éditeur riche : un site de CETTE entité (geste final du 08/12).
                   default_site_name: current_tenant.default_site&.name,
                   # V2-13 : réglage « Badges » de l'entité (écrans du badge : numéro saisi ou Exos).
                   badge_mode: current_tenant.badge_mode }
      if EvacuationPolicy.new(pundit_user, Evacuation).emergency_pdf?
        write_offline_marker_cookie
      else
        delete_offline_marker_cookie
      end
    end
  end
end
