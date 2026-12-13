# frozen_string_literal: true

module App
  module Admin
    # Onglet « Parcours » du Studio de la tablette (V2-14 × V2-17/18, ADR-0032 ; contrat du jumeau et de la publication §8) :
    # l'onglet lit et enregistre le BROUILLON de parcours de chaque type ; il ne publie jamais (un seul « Publier… », celui
    # de la coquille, fige toutes les parts par KioskPublication). Un parcours impossible n'est jamais enregistré (CDC P5) :
    # 422 avec les erreurs du validateur ({ key: "journey.errors.<code>", details }), rien n'est écrit. Réglages de
    # l'entité : settings.manage ; un type d'une autre entité est introuvable (404 neutre).
    class JourneysController < BaseController
      after_action :verify_policy_scoped, only: :index

      def index
        authorize VisitorType
        types = policy_scope(VisitorType).ordered.includes(:form_fields).to_a
        published = published_part
        render json: { steps: Journey::Steps::CATALOG.keys, facts: Journey::Steps::FACTS.keys,
                       visitor_types: types.map { |type| type_json(type, published) } }
      end

      # Enregistre le brouillon du type (PUT/PATCH), après validation avec les champs du type. `base_sha256` =
      # empreinte du brouillon tel que l'écran l'a lu (contrôle optimiste, revue E6 M2) : différente de l'actuelle,
      # 409 stale et rien n'est écrit.
      def draft
        type = find_type
        authorize type, :update?
        document = submitted_document
        errors = validation_errors(document, type)
        return render(json: { errors: errors }, status: :unprocessable_content) if errors.any?

        write_draft(type) { |draft| draft.save_draft!(document, author: current_user) }
      end

      # Vérifie un document sans rien enregistrer (garde-fous en direct de l'éditeur).
      def validate
        type = find_type
        authorize type, :update?
        render json: { errors: validation_errors(submitted_document, type) }
      end

      # Versions figées du type, de la plus récente à la plus ancienne.
      def versions
        type = find_type
        authorize type, :show?
        list = JourneyVersion.frozen_versions.where(visitor_type_id: type.id).order(number: :desc)
        render json: { versions: list.map { |version| version_json(version) } }
      end

      # Une version figée du type (désignée par son public_id), document compris ; un brouillon, la version d'un autre
      # type ou d'une autre entité est introuvable (404 neutre).
      def version
        type = find_type
        authorize type, :show?
        version = JourneyVersion.frozen_versions.find_by!(visitor_type_id: type.id, public_id: params.expect(:version).to_s)
        render json: { version: version_json(version).merge(document: version.document) }
      end

      # Le brouillon reprend le document d'une version figée du type (désignée par son public_id) ; rien n'est publié.
      # La version est revalidée avec les champs ACTUELS du type (revue E6 j1) : 422 et rien d'écrit si elle ne l'est
      # plus ; `base_sha256` comme pour draft (409 stale).
      def restore
        type = find_type
        authorize type, :update?
        version = JourneyVersion.frozen_versions.find_by!(visitor_type_id: type.id, public_id: params.expect(:version).to_s)
        errors = validation_errors(version.document, type)
        return render(json: { errors: errors }, status: :unprocessable_content) if errors.any?

        write_draft(type) do |draft|
          draft.update!(document: version.document, author: current_user)
          Seuil::Audit.record("journey.draft_restored", subject: draft,
                                                        after: { "visitor_type" => type.public_id, "version" => version.number, "body_sha256" => draft.sha256 })
        end
      end

      private

      # Écriture du brouillon sous verrou de sa ligne, après comparaison de base_sha256 avec l'empreinte actuelle
      # (brouillon pas encore créé : base_sha256 vide attendu). Différente : 409 { error: "stale", modified_by,
      # modified_at } et rien n'est écrit.
      def write_draft(type)
        base = params[:base_sha256].presence&.to_s
        stale = false
        current = nil
        JourneyVersion.transaction do
          current = JourneyVersion.drafts.lock.find_by(visitor_type_id: type.id)
          stale = current ? current.sha256 != base : !base.nil?
          raise ActiveRecord::Rollback if stale

          current ||= JourneyVersion.draft_for(type)
          yield current
        end
        return render json: { draft: draft_json(current) } unless stale

        render json: { error: "stale", modified_by: current&.author&.name, modified_at: current&.updated_at&.iso8601 }, status: :conflict
      end

      def find_type = policy_scope(VisitorType).find_by_public_id!(params.expect(:id))

      # Le document arrive en JSON brut (objets imbriqués) : jamais filtré par les paramètres forts, toujours validé.
      def submitted_document
        document = request.request_parameters["document"]
        document.is_a?(Hash) ? document : nil
      end

      def validation_errors(document, type)
        return [ { key: "journey.errors.malformed", details: {} } ] unless document

        Journey::Validator.new(document, fields: Journey::Validator.fields_for(type)).errors
      end

      # Part « journeys » de la version servie au site demandé (?site=public_id), ou nil.
      def published_part
        return nil if params[:site].blank?

        site = policy_scope(Site).find_by_public_id!(params[:site].to_s)
        site_tenant = site.site_tenant_for(current_tenant)
        site_tenant && KioskPublication.part(:journeys, site_tenant, at: Time.current)
      end

      def type_json(type, published)
        draft = JourneyVersion.drafts.find_by(visitor_type_id: type.id)
        latest = JourneyVersion.latest_frozen_for(type)
        entry = published&.dig("types", type.public_id)
        served = entry && JourneyVersion.frozen_versions.find_by(visitor_type_id: type.id, public_id: entry["version"])
        {
          public_id: type.public_id, key: type.key, name_i18n: type.name_i18n,
          fields: condition_fields(type),
          # La tablette saute « Formulaire » sans champ personnalisé affiché (KioskConfiguration, store.flow) : le Studio le dit.
          has_form_fields: type.form_fields.any? { |field| !field.standard? && !field.hidden? },
          draft: draft ? draft_json(draft) : { document: (latest&.document || Journey::Legacy.from(type)), sha256: nil, updated_at: nil },
          latest_version: latest && version_json(latest),
          published_version: served && version_json(served)
        }
      end

      # Champs du type qui peuvent mener un aiguillage : oui/non et listes, hors champs standard (Validator).
      def condition_fields(type)
        type.form_fields.reject(&:standard?).select { |field| %w[boolean list].include?(field.kind) }.map do |field|
          options = field.kind == "list" ? Array(field.options).map { |option| { value: option["value"], label_i18n: option["label_i18n"] } } : []
          { key: field.key, kind: field.kind, label_i18n: field.label_i18n, options: options }
        end
      end

      def draft_json(draft) = { document: draft.document, sha256: draft.sha256, updated_at: draft.updated_at&.iso8601 }

      def version_json(version)
        { id: version.public_id, number: version.number, sha256: version.sha256, frozen_at: version.frozen_at&.iso8601 }
      end
    end
  end
end
