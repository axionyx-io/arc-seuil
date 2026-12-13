# frozen_string_literal: true

module App
  # Gestion des kiosques de l'entité (ADM-11) : enregistrement sur un site de l'entité, nom et imprimante, liste avec
  # statut (en ligne, hors ligne depuis, révoqué), code d'activation à usage unique, révocation. JSON pour l'application
  # Vue du back-office.
  class KiosksController < BaseController
    after_action :verify_policy_scoped, only: :index

    def index
      authorize Kiosk # SECU-10 (matrice des routes) : 403 hors settings.manage, comme les autres écrans du paramétrage
      kiosks = policy_scope(Kiosk).includes(:site).order(:name)
      # server_time : heure de la lecture, affichée si une relecture échoue ensuite (« Liste de HH:MM, pas à jour » ;
      # ordre d'Axionyx du 28/11).
      render json: { kiosks: kiosks.map { |k| kiosk_json(k) },
                     sites: current_tenant.sites.order(:name).map { |site| { public_id: site.public_id, name: site.name } },
                     server_time: Time.current.iso8601(3) }
    end

    def create
      authorize Kiosk
      site = current_tenant.sites.find_by_public_id!(params.expect(kiosk: [ :site ])[:site])
      kiosk = site.kiosks.create!(kiosk_params)
      Seuil::Audit.record("kiosk.created", subject: kiosk, after: { "site" => site.public_id })
      render json: { kiosk: kiosk_json(kiosk) }, status: :created
    end

    def update
      kiosk = find_kiosk
      authorize kiosk
      kiosk.update!(kiosk_params)
      Seuil::Audit.record("kiosk.updated", subject: kiosk, after: { "fields" => kiosk.saved_changes.keys - %w[updated_at] })
      render json: { kiosk: kiosk_json(kiosk) }
    end

    def activation_code
      kiosk = find_kiosk
      authorize kiosk
      code = kiosk.issue_activation_code!
      Seuil::Audit.record("kiosk.activation_code_issued", subject: kiosk)
      render json: { kiosk: kiosk_json(kiosk), code: code, expires_at: kiosk.activation_expires_at }
    end

    def revoke
      kiosk = find_kiosk
      authorize kiosk
      cleared = kiosk.revoke!
      Seuil::Audit.record("kiosk.revoked", subject: kiosk, before: { "active" => true }, after: { "active" => false, "activation_code_cleared" => cleared })
      render json: { kiosk: kiosk_json(kiosk) }
    end

    private

    def find_kiosk
      policy_scope(Kiosk).find_by_public_id!(params[:id])
    end

    def kiosk_params
      params.expect(kiosk: %i[name printer_name entrance_key]) # entrée du site (ADM-16), contrôlée par le modèle
    end

    def kiosk_json(kiosk)
      { public_id: kiosk.public_id, name: kiosk.name, site: kiosk.site.name, site_id: kiosk.site.public_id, time_zone: kiosk.site.time_zone,
        printer_name: kiosk.printer_name, entrance_key: kiosk.entrance_key, entrances: kiosk.site.entrance_list.map { |e| { key: e["key"], name: kiosk.site.entrance_name(e["key"]) } },
        active: kiosk.active?, online: kiosk.online?, last_seen_at: kiosk.last_seen_at,
        offline_since: kiosk.active? && !kiosk.online? ? kiosk.last_seen_at : nil, revoked_at: kiosk.revoked_at }
    end
  end
end
