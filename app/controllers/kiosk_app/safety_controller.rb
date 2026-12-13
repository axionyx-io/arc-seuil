# frozen_string_literal: true

module KioskApp
  # Consignes de sécurité du type (KIO-12) : `show` dit à la tablette si elles sont dues pour un pré-annoncé (par son
  # jeton) et les sert ; pour un visiteur sans rendez-vous, selon la MÊME règle que l'arrivée (correspondance forte :
  # nom ET e-mail saisis, SafetyBriefing.due?), pour que l'écran vienne à sa place dans le parcours et que l'arrivée ne
  # soit jamais refusée ensuite (audit neutre du 26/11 : 422 puis consignes « avec une erreur »). Révise la
  # G5 du 13/11 (LOW 1, révision acceptée le 27/11) : l'arrivée elle-même révélait déjà la même chose ; 20 par minute et
  # par appareil (Rack::Attack « kiosk/screens/device »), jamais depuis le téléphone, aucun nom renvoyé. `video` sert la vidéo courte du type par plages
  # d'octets (Range), comme l'exige Safari sur iPad, depuis un cache borné (SafetyVideoCache, LOW 2).
  class SafetyController < BaseController
    include TenantScoped
    include ReturningParam

    allow_preview :show, :video
    allow_remote :show, :video # KIO-14

    rescue_from QrToken::Rejected do
      render json: { error: "not_found" }, status: :not_found
    end

    def show
      visitor_type, visitor = target
      due = SafetyBriefing.due?(visitor_type, visitor, site_tenant: chosen_site_tenant)
      # g3 : la balise <video> n'envoie pas l'en-tête X-Seuil-Release ; la version que ce visiteur voit suit dans l'adresse.
      release = KioskPublication.release_for(chosen_site_tenant)&.public_id
      video_url = kiosk_safety_video_path(tenant: chosen_tenant.public_id, visitor_type: visitor_type.public_id, release: release,
                                          v: TextsPart.safety_video(visitor_type, chosen_site_tenant)&.checksum.to_s.first(8), preview_token: preview && preview_token,
remote_token: Current.kiosk_remote && remote_token)
      render json: { due: due }.merge(due ? SafetyBriefing.present(visitor_type, video_url: video_url, site_tenant: chosen_site_tenant) : {})
    end

    def video
      Current.kiosk_release ||= params[:release].to_s.first(36).presence # g3 : version du visiteur, portée par l'adresse
      # Vidéo PUBLIÉE (part « texts », revue de b039526e T-M3), sinon directe sans aucune publication ; lue par l'identifiant
      # du type dans la version, pas par le type courant : un type supprimé (brouillon) reste servi jusqu'à Publier.
      blob = TextsPart.safety_video_for(params.expect(:visitor_type), chosen_site_tenant)
      raise ActiveRecord::RecordNotFound unless blob

      send_range(SafetyVideoCache.fetch(blob), "video/mp4")
    end

    private

    def preview_token
      super || params[:preview_token].presence
    end

    # Identité saisie par un visiteur sans rendez-vous (prénom, nom, e-mail), pour la correspondance forte seulement ;
    # jamais depuis le téléphone (KIO-14 : session hors de la vue de l'accueil, revue sécurité du 27/11, MEDIUM 2).
    def walk_in_identity
      return {} if Current.kiosk_remote

      params.fetch(:identity, {}).permit(:first_name, :last_name, :email).to_h
    end

    # Téléphone (KIO-14) : la balise <img>/<video> ne porte pas d'en-tête ; le jeton suit dans l'adresse.
    def remote_token
      super || params[:remote_token].presence
    end

    def target
      if params[:token].present?
        # Même règle de dispense que l'arrivée (téléphone : invitation seulement, décision de 22h28).
        arrival = KioskAnnouncedArrival.new(site: current_site, kiosk: current_kiosk, tenant: chosen_tenant, token: params[:token]).resolve!
        [ arrival.visit_visitor.visit.visitor_type, arrival.dispense_visitor ]
      else
        # Jamais de « déjà venu » au téléphone (22h00, (1)) ; fiche du jeton retirée si l'identité tapée en reconnaît une
        # autre (ReturningIdentity, Axionyx 07/12 15h54).
        returning = Current.kiosk_remote ? nil : ReturningIdentity.keep(dispensing_returning, walk_in_identity, site: current_site)
        [ Journey::Listing.find!(params.expect(:visitor_type), chosen_site_tenant), returning || Visitor.match_strong(walk_in_identity) ]
      end
    end

    # Une seule plage « bytes=début-fin » (ce que demandent les navigateurs pour une vidéo) ; sinon le fichier entier.
    def send_range(data, type)
      response.headers["Accept-Ranges"] = "bytes"
      response.headers["X-Content-Type-Options"] = "nosniff"
      match = request.headers["Range"].to_s.match(/\Abytes=(\d+)-(\d*)\z/)
      return send_data(data, type: type, disposition: "inline") unless match

      first = match[1].to_i
      last = [ match[2].presence&.to_i || (data.bytesize - 1), data.bytesize - 1 ].min
      if first > last
        response.headers["Content-Range"] = "bytes */#{data.bytesize}"
        return head :range_not_satisfiable
      end

      response.headers["Content-Range"] = "bytes #{first}-#{last}/#{data.bytesize}"
      send_data(data.byteslice(first..last), type: type, disposition: "inline", status: :partial_content)
    end
  end
end
