# frozen_string_literal: true

module App
  module Admin
    # Brouillon de la mise en page de la tablette (V2-17, part « appearance » d'ADR-0031) pour un site de l'entité :
    # lire, puis enregistrer. Enregistrer n'écrit que le brouillon (KioskLayout) : rien n'atteint la tablette avant
    # « Publier… » (KioskReleasesController). Verrou optimiste : un enregistrement fait sur une version périmée du
    # brouillon répond 409 et ne remplace rien. Une seule permission (settings.manage, organisation des lots §8) ; site d'une
    # autre entité : 404 neutre.
    class KioskLayoutsController < BaseController
      def show
        site = find_site
        render json: layout_json(KioskLayout.draft_for(site_tenant(site)), site_tenant(site))
      end

      def update
        site = find_site
        layout = KioskLayout.draft_for(site_tenant(site))
        document = request.request_parameters["document"]
        return render(json: { error: "invalid", field: "document" }, status: :unprocessable_content) unless document.is_a?(Hash)
        return render(json: stale_json(layout), status: :conflict) if stale?(layout)

        before = layout.persisted? ? layout.document : nil
        layout.assign_attributes(document: document, updated_by: current_user)
        # Couleur d'abord (elle efface les variantes d'avant : revue g1), puis le document du client tel qu'envoyé, ses
        # variantes comprises.
        saved = KioskLayout.transaction do
          sync_primary!(site_tenant(site), document, params[:read_primary])
          layout.save || raise(ActiveRecord::Rollback)
        end
        return render json: invalid_json(layout.problems), status: :unprocessable_content unless saved

        Seuil::Audit.record("kiosk_layout.updated", subject: site,
                            before: before && { "sha" => digest(before) }, after: { "sha" => digest(layout.document) })
        render json: layout_json(layout.reload, site_tenant(site).reload)
      rescue ActiveRecord::RecordInvalid # couleur refusée par les réglages du site : rien d'écrit (transaction annulée)
        render json: invalid_json([ "color:primary" ]), status: :unprocessable_content
      rescue ActiveRecord::StaleObjectError, ActiveRecord::RecordNotUnique
        render json: stale_json(KioskLayout.draft_for(site_tenant(site))), status: :conflict
      end

      private

      # Refus dit à l'écran (démo 272f0f55, relecture2 17h53 : « Enregistrement impossible : réessayez. », problems
      # ignorés) : chaque code avec sa phrase (KioskParts::Appearance.message, celle de la publication), au plus
      # DETAILS_MAX phrases distinctes puis le nombre restant (revue ap-m2).
      def invalid_json(problems)
        { error: "invalid", problems: problems, details: KioskParts::Appearance.details(problems) }
      end

      def find_site
        site = policy_scope(Site).find_by_public_id!(params.expect(:site))
        authorize site, :update?
        site
      end

      def site_tenant(site) = site.site_tenant_for(current_tenant)

      # Couleur de marque : UNE source, les réglages du site (regeste ac559e84, Axionyx 00h53). Une couleur choisie dans
      # la mise en page y est écrite (brouillon seulement : la tablette ne change qu'à « Publier », décision 23h46), et
      # journalisée comme tout réglage (revue g2). Revue g-M1 (décision 02h24) : écrite SEULEMENT si le client l'a changée
      # par rapport à celle qu'il avait lue (read_primary) : un document relu avant un changement de la fiche ne remet
      # jamais l'ancienne couleur.
      def sync_primary!(site_tenant, document, read_primary)
        primary = document.dig("theme", "primary")
        return unless primary.is_a?(String) && primary.match?(ColorContrast::HEX)
        return if read_primary.is_a?(String) && read_primary.casecmp?(primary)
        return if site_tenant.theme[:colors].to_h.stringify_keys["primary"]&.casecmp?(primary)

        site_tenant.update_settings!("colors" => site_tenant.site_settings.to_h["colors"].to_h.merge("primary" => primary))
        Seuil::Audit.record("site_tenant.updated", subject: site_tenant.site, after: { "fields" => [ "colors" ] })
      end

      # Le client renvoie la lock_version qu'il a lue (nil tant que le brouillon n'est pas enregistré).
      # Forme commune du 409 d'un brouillon (décision 23h03, contrat §3) : qui et quand, rien d'écrit.
      def stale_json(layout)
        { error: "stale", modified_by: layout.persisted? ? layout.updated_by&.name : nil,
          modified_at: layout.persisted? ? layout.updated_at.iso8601 : nil }
      end

      def stale?(layout)
        sent = params[:lock_version].presence && Integer(params[:lock_version].to_s, exception: false)
        layout.persisted? ? sent != layout.lock_version : sent.present?
      end

      def digest(document) = KioskRelease.digest(document).first(16)

      # Revue g-M1 : le document rendu porte la couleur des RÉGLAGES (même source que l'aperçu et la publication), jamais
      # celle figée à l'enregistrement ; read_primary est cette couleur, à renvoyer avec le PUT.
      def layout_json(layout, site_tenant)
        served = KioskParts::Appearance.draft_document(site_tenant)
        document = KioskLayoutDocument.new(served)
        { id: layout.persisted? ? layout.public_id : nil, saved: layout.persisted?, lock_version: layout.persisted? ? layout.lock_version : nil,
          document: served, read_primary: served.dig("theme", "primary"), problems: document.problems,
          variants: { primary_light: document.primary_light, primary_dark: document.primary_dark },
          # Bloc « Texte » riche (V2 point 15) : documents par bloc et par langue pour l'éditeur ; un bloc d'avant, sans
          # document, converti à la lecture (sans perte, rien de réécrit).
          text_docs: document.text_documents.transform_values { |docs| docs.transform_values(&:to_h) },
          updated_at: layout.updated_at&.iso8601 }
      end
    end
  end
end
