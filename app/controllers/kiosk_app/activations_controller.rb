# frozen_string_literal: true

module KioskApp
  # Activation d'une tablette par code à usage unique (ADM-11), remis par un administrateur.
  class ActivationsController < BaseController
    skip_before_action :authenticate_kiosk!
    # Refus par débit (Rack::Attack, 10 essais par minute et par adresse) : rendu par Rack::Attack.throttled_responder
    # (config/initializers/rack_attack.rb), qui appelle cette action ; elle n'écrit rien.
    skip_forgery_protection only: :throttled

    # Page d'activation restée ouverte, session expirée : le jeton CSRF du formulaire est refusé ;
    # la tablette affichait une page d'erreur générique sans dire quoi faire. Rien n'est activé : la page le dit et
    # repart avec un jeton neuf, le même code peut être saisi à nouveau.
    rescue_from ActionController::InvalidAuthenticityToken do
      flash.now[:alert] = t("kiosk.activation.expired_page")
      render :new, status: :unprocessable_content
    end

    def new
      render :new, status: :ok
    end

    def create
      kiosk, token = Kiosk.activate!(params[:code].to_s, user_agent: request.user_agent)
      if kiosk
        write_device_cookie(token)
        journal_activation(kiosk)
        redirect_to kiosk_root_path, notice: t("kiosk.activation.done", name: kiosk.name)
      else
        # Code inconnu ou périmé : journal Rails seulement, jamais le code ; aucune ligne d'audit imposée par un tiers.
        Rails.logger.info({ event: "kiosk.activation_refused" }.to_json)
        flash.now[:alert] = t("kiosk.activation.invalid")
        render :new, status: :unprocessable_content
      end
    end

    # « Borne activée » au Journal de CHAQUE entité du site de la borne (contrôle d'Axionyx du 28/11 sur d47b31f8) :
    # celles qui voient la borne dans leur écran Bornes ; auparavant écrit dans la chaîne globale, que l'écran ne lit pas.
    # Sujet la borne, acteur l'appareil ; détails sans secret (jamais le code ni le jeton) : site, et réactivation si la
    # borne avait déjà servi (dernier signe de vie connu avant cette activation).
    def journal_activation(kiosk)
      reactivation = kiosk.last_seen_at_before_last_save.present?
      kiosk.site.tenants.each do |tenant|
        Seuil::Audit.record("kiosk.activated", actor: kiosk, tenant: tenant, subject: kiosk,
                                               after: { "site" => kiosk.site.public_id, "reactivation" => reactivation })
      end
    end

    # Trop d'essais : la page d'activation le dit, au lieu d'une réponse JSON brute affichée telle
    # quelle par le navigateur de la tablette.
    def throttled
      flash.now[:alert] = t("kiosk.activation.throttled")
      render :new, status: :too_many_requests
    end
  end
end
