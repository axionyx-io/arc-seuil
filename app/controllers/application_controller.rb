# frozen_string_literal: true

class ApplicationController < ActionController::Base
  include Pundit::Authorization

  # Navigateurs modernes seulement (Rails 8) ; le kiosque iPadOS 17+ en fait partie (CDC §8.3).
  allow_browser versions: :modern, block: -> { render plain: "navigateur non supporté", status: :upgrade_required }

  before_action :set_request_context
  around_action :switch_locale

  rescue_from Pundit::NotAuthorizedError do
    respond_to do |format|
      format.html { render file: Rails.public_path.join("403.html"), status: :forbidden, layout: false }
      format.any { render json: { error: "forbidden" }, status: :forbidden }
    end
  end

  # Un enregistrement hors de portée est introuvable, sans écho de l'identifiant demandé (SECU-04).
  rescue_from ActiveRecord::RecordNotFound do
    respond_to do |format|
      format.html { render file: Rails.public_path.join("404.html"), status: :not_found, layout: false }
      format.any { render json: { error: "not_found" }, status: :not_found }
    end
  end

  private

  def set_request_context
    Current.request_id = request.request_id
    Current.ip = request.remote_ip
    Current.user_agent = request.user_agent
  end

  def switch_locale(&)
    locale = params[:locale].presence || cookies[:seuil_locale].presence || session[:locale].presence || http_accept_locale || I18n.default_locale
    locale = I18n.default_locale unless I18n.available_locales.map(&:to_s).include?(locale.to_s)
    # Langue choisie sur une page (lien FR · DE · EN, menu du back-office) gardée dans un cookie à part (jamais réécrit
    # par une réponse JSON concurrente qui porterait l'ancienne session) ; jamais par un appel d'API ou un JSON (audit
    # neutre du 26/11 : « le paramètre de langue n'est pas conservé »). Réglage de présentation, sans donnée personnelle.
    if params[:locale].present? && locale.to_s == params[:locale].to_s && request.get? && request.format.html?
      cookies[:seuil_locale] = { value: locale.to_s, expires: 1.year, same_site: :lax, secure: request.ssl?, httponly: true }
    end
    I18n.with_locale(locale, &)
  end

  def http_accept_locale
    request.env["HTTP_ACCEPT_LANGUAGE"].to_s.scan(/[a-z]{2}/i).map(&:downcase).find { |l| I18n.available_locales.map(&:to_s).include?(l) }
  end
end
