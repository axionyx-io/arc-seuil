# frozen_string_literal: true

module App
  module Admin
    # Publication de la tablette d'un site de l'entité (V2-18, ADR-0031) : voir la version publiée et la programmée, l'état
    # de chaque tablette et le créneau proposé ; publier maintenant, dans N minutes ou à une date et une heure DU SITE ;
    # modifier l'heure ou annuler une programmée. Une seule permission (settings.manage, organisation des lots §8). Site ou
    # version d'une autre entité : 404 neutre.
    class KioskReleasesController < BaseController
      MINUTES = 1..1440
      HISTORY = 10

      rescue_from KioskPublication::Unpublishable do |error|
        render json: { error: "unpublishable", problems: error.problems }, status: :unprocessable_content
      end
      rescue_from KioskPublication::NotScheduled do
        render json: { error: "not_scheduled" }, status: :conflict
      end
      rescue_from KioskPublication::NotRestorable do
        render json: { error: "not_restorable" }, status: :conflict
      end

      def index
        site = find_site
        render json: overview(site)
      end

      def create
        site = find_site
        at = requested_time(site)
        return if performed?

        KioskPublication.publish!(site_tenant(site), author: current_user, at: at)
        render json: overview(site), status: :created
      end

      def update
        release = find_release
        # « Publier maintenant » du bandeau : la version programmée TELLE QUELLE part tout de suite (when=now).
        at = requested_time(release.site) || Time.current
        return if performed?

        KioskPublication.reschedule!(release, at: at, by: current_user)
        render json: overview(release.site)
      end

      # Retour arrière : la version :id (déjà servie) est republiée maintenant sous un nouveau numéro.
      def restore
        release = find_release
        KioskPublication.restore!(release, by: current_user)
        render json: overview(release.site), status: :created
      end

      def destroy
        release = find_release
        KioskPublication.cancel!(release, by: current_user)
        render json: overview(release.site)
      end

      private

      def find_site
        site = policy_scope(Site).find_by_public_id!(params.expect(:site))
        authorize site, :update?
        site
      end

      def find_release
        release = KioskRelease.find_by!(public_id: params.expect(:id))
        authorize release.site, :update?
        raise ActiveRecord::RecordNotFound unless policy_scope(Site).exists?(release.site_id)

        release
      end

      def site_tenant(site) = site.site_tenant_for(current_tenant)

      # nil = maintenant ; « minutes » (1 à 1440) ; ou « date » + « time » (AAAA-MM-JJ, HH:MM) dans le fuseau du site,
      # jamais dans le passé.
      def requested_time(site)
        case params[:when]
        when nil, "now" then nil
        when "in"
          minutes = Integer(params[:minutes].to_s, exception: false)
          return invalid("minutes") unless minutes && MINUTES.cover?(minutes)

          minutes.minutes.from_now
        when "at"
          at = site_time(site, params[:date], params[:time])
          return invalid("time") if at.nil? || at <= Time.current

          at
        else invalid("when")
        end
      end

      def site_time(site, date, time)
        return nil unless date.to_s.match?(/\A\d{4}-\d{2}-\d{2}\z/) && time.to_s.match?(/\A\d{2}:\d{2}\z/)

        zone = ActiveSupport::TimeZone[site.time_zone] || Time.zone
        parsed = zone.parse("#{date} #{time}")
        # Heure qui n'existe pas (passage à l'heure d'été) : refusée plutôt que décalée en silence.
        parsed if parsed&.strftime("%Y-%m-%d %H:%M") == "#{date} #{time}"
      rescue ArgumentError
        nil
      end

      def invalid(field)
        render json: { error: "invalid", field: field }, status: :unprocessable_content
        nil
      end

      def overview(site)
        site_tenant = site_tenant(site)
        # Programmée dont l'heure est passée (tâche de fond arrêtée ou en retard) : promue ici comme le ferait la tâche
        # (idempotent, sous verrou) ; l'écran ne montre jamais « programmée … dans 0 h 0 min » après l'heure.
        KioskRelease.transaction { KioskPublication.promote_due!(site) }
        effective = KioskPublication.release_for(site_tenant, requested: nil)
        scheduled = KioskRelease.scheduled_for(site)
        # Lecture PURE du brouillon (décision 23h03) : afficher le Studio ne fige ni ne crée rien ; une part en échec est
        # rendue dans draft.problems (200), jamais en 500.
        preview = KioskPublication.preview(site_tenant)
        draft_sha = preview[:snapshot] && KioskRelease.digest(preview[:snapshot])
        {
          site: { public_id: site.public_id, name: site.name, time_zone: site.time_zone },
          server_time: Time.current.iso8601,
          published: effective && release_json(effective),
          scheduled: scheduled && release_json(scheduled),
          draft: { changed_since_published: effective.nil? || effective.snapshot_sha256 != draft_sha,
                   # Démo V2 07/12 : n°1 « accueil d'avant le Studio », brouillon jamais enregistré.
                   initial: effective.present? && effective.snapshot_sha256 != draft_sha &&
                            KioskPublication.untouched_since_initial?(site_tenant, effective, preview[:snapshot]),
                   changed_since_scheduled: scheduled.present? && scheduled.snapshot_sha256 != draft_sha,
                   problems: preview[:failed].transform_values { |m| [ m ] }.merge(KioskPublication.problems(site_tenant)) { |_, a, b| (a + b).uniq },
                   preview_failed: preview[:failed].keys,
                   # Jumeau du Studio : le BROUILLON par preview (lecture pure), part par part.
                   parts: twin_parts(site_tenant, preview[:snapshot]&.dig("parts")) },
          kiosks: site.kiosks.order(:name).map { |kiosk| kiosk_json(kiosk, effective) },
          suggestion: KioskQuietSlot.new(site_tenant).call.as_json,
          history: KioskRelease.for_site(site).newest_first.limit(HISTORY).map { |release| release_json(release) }
        }
      end

      # Part « texts » du jumeau : le brouillon porte le texte brut et les documents ; le jumeau lit aussi le HTML que la
      # tablette affichera (site_html, même rendu kiosk_html que /kiosk/state), sinon il montrait les textes SANS mise en
      # forme jusqu'à la première saisie (geste tôt de relecture2 du 08/12, M1). Ajouté à la réponse seulement : l'instantané
      # et son empreinte (draft_sha, « brouillon modifié ») restent ceux de KioskPublication.preview.
      def twin_parts(site_tenant, parts)
        return parts unless parts.is_a?(Hash) && parts["texts"].is_a?(Hash)

        html = TextsPart.site_texts_served(site_tenant, TextsPart::SITE_TEXT_KEYS, release: nil).last
        parts.merge("texts" => parts["texts"].merge("site_html" => html))
      end

      def release_json(release)
        { id: release.public_id, number: release.number, state: release.state, publish_at: release.publish_at.iso8601,
          sha: release.short_sha, author: release.author&.name }
      end

      # État affiché par tablette (ADR-0031 §6) : rien sur un visiteur, seulement « en cours » ou non.
      def kiosk_json(kiosk, effective)
        { id: kiosk.public_id, name: kiosk.name, state: kiosk_state(kiosk, effective),
          applied_at: kiosk.applied_at&.iso8601, last_seen_at: kiosk.last_seen_at&.iso8601 }
      end

      def kiosk_state(kiosk, effective)
        return "offline" unless kiosk.online?
        return "unknown" if effective.nil?
        return "up_to_date" if Array(kiosk.applied_releases).include?(effective.short_sha)
        return "failed" if kiosk.failed_config_version.present? && kiosk.failed_at.to_i >= effective.publish_at.to_i
        return "busy" if kiosk.busy_since.present?

        "pending"
      end
    end
  end
end
