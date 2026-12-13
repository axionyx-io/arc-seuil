# frozen_string_literal: true

module KioskApp
  # Enregistrement sans contact (KIO-14) :
  # - POST /kiosk/remote (tablette activée seulement, jamais en aperçu ni depuis un téléphone) : nouveau QR à usage
  #   unique, 10 minutes, qui ouvre /visit/kiosk?token=… ; journalisé sans le jeton ;
  # - GET /visit/kiosk?token=… (téléphone du visiteur, espace public) : lie la session à ce téléphone (cookie HttpOnly),
  #   puis rend la coquille du kiosque en mode « téléphone » : les appels /kiosk/* portent X-Seuil-Remote et n'ouvrent
  #   que les actions du parcours d'arrivée (BaseController.allow_remote) ; l'arrivée consomme la session. Rien ne
  #   revient à la tablette. Refus neutres (404, 410 si expirée ou déjà utilisée), motif journalisé.
  #   Le jeton ne reste pas dans la barre d'adresse (audit neutre du 26/11) : la page le retire (history.replaceState) et
  #   un rechargement de /visit/kiosk le relit dans un cookie chiffré HttpOnly, limité à cette adresse et à ce téléphone.
  class RemotesController < HomeController
    TOKEN_COOKIE = :seuil_remote_token

    skip_before_action :authenticate_kiosk!, only: :show
    allow_remote :show # la page elle-même porte le jeton (vérifié par KioskRemoteSession.open!)

    def create
      return head :not_found if preview || Current.kiosk_remote || !remote_allowed?

      session, token = KioskRemoteSession.issue!(current_kiosk)
      Seuil::Audit.record("kiosk.remote_issued", actor: current_kiosk, tenant: nil, after: { "kiosk" => current_kiosk.public_id })
      url = guest_kiosk_remote_url(token: token)
      render json: { qr: QrImage.data_uri(url), expires_at: session.expires_at.iso8601 }
    end

    def show
      # L'URL porte le jeton : ni Referer, ni cache partagé (comme l'aperçu, ADM-08).
      response.headers["Referrer-Policy"] = "no-referrer"
      token = remote_token
      session, cookie = KioskRemoteSession.open!(token, cookies.signed[KioskRemoteSession::PHONE_COOKIE])
      Current.kiosk = session.kiosk
      return reject_remote("internal", page: true) unless remote_allowed? # V2, E3 : installation interne
      cookies.signed[KioskRemoteSession::PHONE_COOKIE] = { value: cookie, httponly: true, secure: request.ssl?, same_site: :strict,
                                                           path: "/", expires: KioskRemoteSession::JOURNEY_MAX.from_now }
      cookies.encrypted[TOKEN_COOKIE] = { value: token, httponly: true, secure: request.ssl?, same_site: :strict,
                                          path: guest_kiosk_remote_path, expires: KioskRemoteSession::JOURNEY_MAX.from_now }
      Current.kiosk = session.kiosk
      Current.kiosk_remote = session
      Seuil::Audit.record("kiosk.remote_opened", actor: session.kiosk, tenant: nil, after: { "kiosk" => session.kiosk.public_id })
      @context = state_payload.merge(remote: { token: token, expires_at: session.expires_at.iso8601 })
      render "kiosk_app/home/show"
    rescue KioskRemoteSession::Rejected => e
      reject_remote(e.reason, page: true)
    end

    private

    def remote_token
      action_name == "show" ? (params[:token].presence || cookies.encrypted[TOKEN_COOKIE].presence) : super
    end
  end
end
