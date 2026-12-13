# frozen_string_literal: true

module App
  module Admin
    # Règlements de l'entité (ADM-07) : titre et texte par langue (Markdown restreint, aperçu assaini),
    # validité de la signature en jours, activation ; modifier le texte crée la version suivante. PDF par
    # langue et document de sécurité déposé (PDF, 5 Mo, chiffré au repos).
    class PoliciesController < BaseController
      # Refus qui porte sur le TEXTE du règlement (lot du 11/12, item 13, limite bs-m3) : « field: "body" » dit à l'écran
      # d'amener l'éditeur, légende comprise, et d'y poser le message (comme la fiche du site et le Studio).
      BODY_ATTRIBUTES = %i[body_doc_i18n body_i18n].freeze

      rescue_from ActiveRecord::RecordInvalid do |error|
        payload = { error: "invalid", details: error.record.errors.full_messages }
        payload[:field] = "body" if error.record.is_a?(Policy) && body_refusal?(error.record)
        render json: payload, status: :unprocessable_content
      end
      include PublishedTextsFreeze

      after_action :verify_policy_scoped, only: :index

      def index
        authorize Policy
        policies = policy_scope(Policy).order(:kind, version: :desc)
        current = policies.select(&:active).index_by(&:kind)
        render json: { policies: policies.map { |p| policy_json(p) }, current: current.transform_values(&:public_id), kinds: Policy::KINDS }
      end

      def show
        policy = find_policy
        authorize policy
        render json: { policy: policy_json(policy, detail: true) }
      end

      def create
        authorize Policy
        freeze_served_texts! # gel paresseux de la part « texts »
        attributes = policy_params.merge(params.expect(policy: [ :kind ]))
        docs = attributes.delete("body_doc_i18n")
        upload = checked_document!(Policy.new(attributes))
        policy = Policy.transaction do
          Policy.where(kind: attributes[:kind]).lock.load
          rich = docs ? Policy.new.assign_documents(docs).attributes.slice("body_format", "body_doc_i18n", "body_i18n") : {}
          created = Policy.create!(attributes.except(:active).merge(rich).merge(version: Policy.next_version(attributes[:kind]), active: false))
          attach_document!(created, upload)
          created.activate!
          created
        end
        Seuil::Audit.record("policy.created", subject: policy, after: policy.audit_state.merge("kind" => policy.kind))
        render json: { policy: policy_json(policy, detail: true) }, status: :created
      rescue ActiveRecord::RecordNotUnique
        # Premier règlement d'un type créé deux fois en même temps : le verrou ne porte sur aucune ligne.
        render json: { error: "conflict", details: [ t("app.admin.policies.conflict") ] }, status: :conflict
      rescue RichText::Document::Invalid => e
        rich_error(e)
      end

      def update
        policy = find_policy
        authorize policy
        freeze_served_texts!
        attributes = params.key?(:policy) ? policy_params : {}
        before = policy.audit_state
        upload = checked_document!(policy)
        removal = params[:remove_document].present? && policy.document.attached?
        revised = Policy.transaction do
          # Verrou optimiste (c3) : version de travail ET révision vue par l'écran, sous le verrou du type.
          if params[:revision].present?
            policy.lock_working!
            policy.check_revision!(params[:revision])
          end
          result = policy.revise!(attributes.except(:active), document_change: upload.present? || removal)
          # Purge après validation, et seulement sur une version jamais signée (sinon c'est la copie n+1 qui change).
          result.document.detach if removal && result != policy
          attach_document!(result, upload)
          if attributes.key?(:active)
            result.lock_working! if result == policy # activer ou couper une version remplacée : refusé (N5 : « Remettre en vigueur »)
            toggle_activation!(result, attributes[:active])
          end
          result
        end
        # Purge hors transaction (PC1) : seulement une version jamais signée dont le document est retiré.
        policy.document.purge_later if removal && revised == policy && !upload
        audit_revision(policy, revised.reload, before)
        render json: { policy: policy_json(revised, detail: true) }
      rescue Policy::Superseded => e
        # Version remplacée (geste réel du 02/12, M2) : lecture seule ; seule son activation peut changer. Jugé par le
        # modèle sous verrou (revise!), donc aussi entre deux écritures simultanées.
        render json: { error: "superseded", details: [ t("app.admin.policies.superseded", version: e.version, latest: e.latest) ] }, status: :conflict
      rescue Policy::Stale
        stale_conflict
      rescue RichText::Document::Invalid => e
        rich_error(e)
      end

      # Remettre en vigueur une ancienne version (N5) : une NOUVELLE version naît avec son contenu ; jamais l'ancienne modifiée.
      def restore
        policy = find_policy
        authorize policy, :update?
        freeze_served_texts!
        before = policy.audit_state
        restored = policy.restore!(working: params.require(:working))
        if restored.id == policy.id
          Seuil::Audit.record("policy.activated", subject: restored, after: { "active" => true })
        else
          Seuil::Audit.record("policy.created", subject: restored, before: before,
                                                after: restored.audit_state.merge("kind" => restored.kind, "restored_from" => policy.version))
        end
        render json: { policy: policy_json(restored.reload, detail: true) }
      rescue Policy::Stale
        stale_conflict
      end

      def stale_conflict
        render json: { error: "stale", details: [ t("app.admin.policies.stale") ] }, status: :conflict
      end

      # PDF du règlement dans une langue (pièce jointe des invitations, VIS-03).
      def pdf
        policy = find_policy
        authorize policy
        document = PolicyPdf.new(policy, params[:lang].presence || I18n.locale)
        send_data document.render, filename: document.filename, type: "application/pdf", disposition: "attachment"
      end

      def document
        policy = find_policy
        authorize policy
        raise ActiveRecord::RecordNotFound unless policy.document.attached?

        response.headers["X-Content-Type-Options"] = "nosniff"
        send_data policy.document.download, filename: policy.document.filename.to_s, type: "application/pdf", disposition: "attachment"
      end

      private

      def find_policy
        policy_scope(Policy).find_by_public_id!(params[:id])
      end

      def latest_of(policy)
        policy_scope(Policy).working(policy.kind)
      end

      # Le corps arrive en contenu riche (V2 point 15) : `policy[body_doc]` = JSON { langue: SeuilDoc } (FormData, à
      # cause du document PDF joint). L'ancien `body_i18n` (Markdown restreint) reste accepté pour l'API et les reprises.
      def policy_params
        permitted = params.expect(policy: [ :validity_days, :active, :body_doc, { title_i18n: Tenant::SUPPORTED_LOCALES, body_i18n: Tenant::SUPPORTED_LOCALES } ])
                          .to_h.except("body_doc")
        docs = rich_body
        docs ? permitted.except("body_i18n").merge("body_doc_i18n" => docs) : permitted
      end

      def rich_body
        raw = params.dig(:policy, :body_doc).presence
        return nil unless raw
        raise RichText::Document::Invalid, [ "rich_text.too_large" ] if raw.to_s.bytesize > RichText::Schema.limits.fetch("json_bytes") * Tenant::SUPPORTED_LOCALES.size

        JSON.parse(raw.to_s).to_h.slice(*Tenant::SUPPORTED_LOCALES)
      rescue JSON::ParserError, TypeError
        raise RichText::Document::Invalid, [ "rich_text.not_a_document" ]
      end

      # Seulement si TOUTES les erreurs portent sur le texte : un titre manquant en plus (nouveau règlement vide) garde le
      # message général (data-testid policy-error), jamais posé sur l'éditeur (passe WebKit du 11/12, below_sticky_top).
      def body_refusal?(policy)
        reference_missing = t("app.admin.policies.reference_text_missing", locale_name: I18n.default_locale.to_s.upcase)
        policy.errors.any? && policy.errors.all? do |error|
          BODY_ATTRIBUTES.include?(error.attribute) || (error.attribute == :base && error.message == reference_missing)
        end
      end

      def rich_error(error)
        render json: { error: "invalid", field: "body", details: error.errors.map { |key| t("app.admin.rich_text_errors.#{key.split(':').first.delete_prefix('rich_text.')}", default: key) } },
               status: :unprocessable_content
      end

      # Document de sécurité (règlement « safety » seulement) : PDF contrôlé par ses octets de tête, AVANT toute
      # écriture. Retourne le fichier accepté, ou nil s'il n'y en a pas.
      def checked_document!(policy)
        return nil if (file = params[:document]).blank?

        check = UploadCheck.call(file, allowed: %w[application/pdf], max_bytes: Policy::DOCUMENT_MAX_BYTES)
        policy.errors.add(:document, t("app.admin.uploads.#{check.error}", max: Policy::DOCUMENT_MAX_BYTES / 1.megabyte)) unless check.ok?
        policy.errors.add(:document, t("app.admin.policies.document_safety_only")) if policy.kind != "safety"
        raise ActiveRecord::RecordInvalid, policy if policy.errors.any?

        file
      end

      def attach_document!(policy, file)
        return if file.nil?

        policy.document.attach(io: file, filename: file.original_filename.to_s.first(120), content_type: "application/pdf")
      end

      def toggle_activation!(policy, active)
        ActiveModel::Type::Boolean.new.cast(active) ? policy.activate! : policy.update!(active: false)
      end

      # Avant/après complets (titre, validité, empreintes du texte et du document) : une modification est
      # toujours reconstituable depuis le journal.
      def audit_revision(original, revised, before)
        after = revised.audit_state
        if revised.id != original.id
          Seuil::Audit.record("policy.created", subject: revised, before: before, after: after.merge("kind" => revised.kind))
        elsif before.except("active") != after.except("active")
          Seuil::Audit.record("policy.updated", subject: revised, before: before, after: after)
        end
        Seuil::Audit.record("policy.activated", subject: revised, after: { "active" => revised.active }) if params.dig(:policy, :active).present?
      end

      def policy_json(policy, detail: false)
        json = { public_id: policy.public_id, kind: policy.kind, version: policy.version, active: policy.active,
                 title: policy.title, validity_days: policy.validity_days, signatures_count: policy.signatures.size,
                 created_at: policy.created_at, updated_at: policy.updated_at, revision: policy.revision, document: policy.document.attached? ? policy.document.filename.to_s : nil }
        return json unless detail

        # body_doc : le corps de chaque langue en contenu riche (une version Markdown est convertie à la lecture, jamais
        # réécrite) ; c'est ce que l'éditeur ouvre.
        latest = latest_of(policy)
        # Versions du même type, pour la comparaison (M1) et le bandeau « remplacée » (M2) ; sans donnée personnelle.
        versions = policy_scope(Policy).where(kind: policy.kind).order(version: :desc).map do |v|
          { public_id: v.public_id, version: v.version, active: v.active, signatures_count: v.signatures.size, created_at: v.created_at }
        end
        json.merge(title_i18n: policy.title_i18n, body_i18n: policy.body_i18n, body_format: policy.body_format,
                   latest: { public_id: latest.public_id, version: latest.version, active: latest.active }, superseded: latest != policy,
                   in_force: policy_scope(Policy).where(kind: policy.kind, active: true).exists?, versions: versions,
                   # Publiée sur une tablette : figée comme une version signée.
                   published: policy.published?,
                   body_doc: Tenant::SUPPORTED_LOCALES.index_with { |l| policy.shown_locale(l) == l ? policy.rich_document(l).to_h : nil }.compact,
                   preview: Tenant::SUPPORTED_LOCALES.index_with { |locale| policy.html(locale) })
      end
    end
  end
end
