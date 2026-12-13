# frozen_string_literal: true

module App
  module Admin
    # Types de visiteurs de l'entité (ADM-04) : nom par langue, parcours au kiosque (écrans ordonnés),
    # envoi du Wi-Fi et du règlement, photo exigée, ordre d'affichage. Supprimer un type le
    # retire (la tablette le sert jusqu'à « Publier ») ; sa ligne est effacée quand plus rien ne la cite.
    class VisitorTypesController < BaseController
      IGNORED_PARAMS = %w[flow flow_rules].freeze # V2-14 (E6) : voir type_params
      include PublishedTextsFreeze
      include RichTextParams

      after_action :verify_policy_scoped, only: :index

      def index
        authorize VisitorType
        types = policy_scope(VisitorType).ordered.includes(:form_fields)
        site_tenant = summary_site_tenant
        render json: { visitor_types: types.map { |type| type_json(type, site_tenant: site_tenant) }, screens: VisitorType::SCREENS,
                       journey_site: site_tenant&.site&.public_id }
      end

      def show
        type = find_type
        authorize type
        # VIS-16 : approbation exigée alors que personne qui détient visits.approve n'a d'adresse.
        render json: { visitor_type: type_json(type, detail: true, site_tenant: summary_site_tenant), screens: VisitorType::SCREENS,
                       approvers_reachable: VisitApproval.reachable_for? }
      end

      def create
        authorize VisitorType
        freeze_served_texts! # gel paresseux de la part « texts » (consignes de sécurité ; Axionyx 07/12 16h30)
        type = VisitorType.new(type_params.merge(params.expect(visitor_type: [ :key ])))
        assign_safety_documents(type)
        VisitorType.transaction do
          type.save!
          type.install_standard_fields!
        end
        Seuil::Audit.record("visitor_type.created", subject: type, after: { "key" => type.key })
        render json: { visitor_type: type_json(type.reload, detail: true) }, status: :created
      end

      def update
        type = find_type
        authorize type
        freeze_served_texts!
        type.assign_attributes(type_params)
        assign_safety_documents(type)
        type.save!
        # Mise en forme seule changée (safety_doc_i18n) : journalisée comme les consignes (même champ affiché).
        changed = (type.saved_changes.keys - %w[updated_at]).map { |key| key == "safety_doc_i18n" ? "safety_text_i18n" : key }.uniq
        Seuil::Audit.record("visitor_type.updated", subject: type, after: { "fields" => changed }) if changed.any?
        render json: { visitor_type: type_json(type, detail: true), approvers_reachable: VisitApproval.reachable_for? }
      end

      # Modèle de parcours (ADM-15) : copie complète du type sous une nouvelle clé.
      def duplicate
        source = find_type
        authorize VisitorType, :create?
        freeze_served_texts!
        copy = VisitorTypeTemplate.duplicate!(source, key: params.expect(:key).to_s,
                                                      name_i18n: params.expect(name_i18n: Tenant::SUPPORTED_LOCALES).to_h)
        render json: { visitor_type: type_json(copy, detail: true) }, status: :created
      end

      # Modèle appliqué à ce type existant (ADM-15, plan l.101) : `template` = un autre type de l'entité ; aperçu des
      # différences, puis application si `apply` (journalisée). Un type d'une autre entité est introuvable (404).
      def apply_template
        target = find_type
        authorize target, :update?
        freeze_served_texts!
        raise VisitorTypeTemplate::Invalid, "modèle requis" if params[:template].blank?

        source = policy_scope(VisitorType).find_by_public_id!(params[:template].to_s)
        applied = ActiveModel::Type::Boolean.new.cast(params[:apply]) == true
        # Parcours du type remplacé par celui du modèle (revue E6 M1) : confirmation explicite, sinon 409 et rien n'est écrit.
        if applied && ActiveModel::Type::Boolean.new.cast(params[:confirm_journey_replace]) != true &&
           (journey = VisitorTypeTemplate.journey_changes(source, target))["replaces_draft"]
          return render json: { error: "journey_replace_unconfirmed", journey: journey.slice("before", "after") }, status: :conflict
        end

        diff = applied ? VisitorTypeTemplate.apply!(source, target) : VisitorTypeTemplate.changes(source, target)
        # Libellé de chaque champ du modèle dans la langue de l'écran : l'aperçu ne montre jamais la clé (point 21, 27/11).
        labels = source.form_fields.to_h { |field| [ field.key, field.label ] }
        render json: { changes: diff.merge("labels" => labels), applied: applied, visitor_type: type_json(target.reload, detail: true) }
      rescue VisitorTypeTemplate::KindConflict => e
        render json: { error: "kind_conflict", details: [ t("app.admin.template_kind_conflict", fields: e.message) ] },
               status: :unprocessable_content
      rescue VisitorTypeTemplate::Invalid
        render json: { error: "invalid", details: [ t("app.forms.invalid") ] }, status: :unprocessable_content
      end

      # Vidéo courte des consignes de sécurité (KIO-12) : MP4 reconnu par ses octets de tête, 30 Mo au plus.
      def attach_safety_video
        type = find_type
        authorize type, :update?
        freeze_served_texts!
        file = params[:video]
        check = UploadCheck.call(file, allowed: %w[video/mp4], max_bytes: VisitorType::SAFETY_VIDEO_MAX_BYTES)
        unless check.ok?
          message = t("app.admin.uploads.#{check.error}", max: VisitorType::SAFETY_VIDEO_MAX_BYTES / 1.megabyte)
          return render json: { error: "invalid", fields: { "video" => message } }, status: :unprocessable_content
        end

        type.safety_video.attach(io: file, filename: "consignes.mp4", content_type: "video/mp4")
        # L'ancienne vidéo est seulement détachée : jamais purgée ici (une publication en cours peut l'avoir figée) ;
        # seule SafetyVideoSweepJob (nuit, sous le verrou de publish!) supprime une vidéo que plus aucune version ne cite.
        Seuil::Audit.record("visitor_type.updated", subject: type, after: { "fields" => [ "safety_video" ] })
        render json: { visitor_type: type_json(type.reload, detail: true) }
      end

      def remove_safety_video
        type = find_type
        authorize type, :update?
        freeze_served_texts!
        if type.safety_video.attached?
          type.safety_video.detach # jamais purgée ici : seule SafetyVideoSweepJob (nuit, sous le verrou de publish!) supprime une vidéo que plus aucune version ne cite
        end
        Seuil::Audit.record("visitor_type.updated", subject: type, after: { "fields" => [ "safety_video" ] })
        render json: { visitor_type: type_json(type.reload, detail: true) }
      end

      # Aperçu du modèle d'étiquette (REC-10) : visiteur fictif, au format du support du site choisi (sinon le premier
      # site de l'entité) ; champs proposés par l'éditeur avant l'enregistrement, sinon ceux du type.
      def label_preview
        type = find_type
        authorize type, :show?
        fields = Array(params[:fields]).map(&:to_s)
        fields = type.label_layout unless fields.any? && fields.uniq == fields && (fields - VisitorType::LABEL_FIELDS).empty?
        site = params[:site].present? ? current_tenant.sites.find_by_public_id!(params[:site]) : default_site(current_tenant.sites.order(:name).to_a)
        pdf = LabelPdf.preview(type, site&.site_tenant_for(current_tenant), host_name: current_user.name, fields: fields)
        response.headers["Cache-Control"] = "no-store"
        send_data pdf.render, filename: "apercu-etiquette.pdf", type: "application/pdf", disposition: "inline"
      end

      def destroy
        type = find_type
        authorize type
        freeze_served_texts!
        VisitorType.transaction do
          Seuil::Audit.record("visitor_type.deleted", subject: type, before: { "key" => type.key })
          type.retire!
          type.purge_if_unused!
        end
        head :no_content
      end

      private

      def find_type
        policy_scope(VisitorType).find_by_public_id!(params[:id])
      end

      # flow et flow_rules ne sont plus acceptés (V2-14, E6, ordre d'Axionyx du 02/12 21h53) : le parcours d'un type ne
      # s'écrit que dans l'onglet Parcours du Studio (brouillon, puis « Publier… » commun). Envoyés par un ancien client,
      # ils sont IGNORÉS (filtrés, sans erreur) : la modification du reste du type passe, et ni le type ni le brouillon de
      # parcours ne bougent. À la création, le parcours vient du défaut ; d'un modèle, de VisitorTypeTemplate.
      # Consignes de sécurité en contenu riche (V2 point 15) : `safety_doc` (éditeur riche) remplace `safety_text_i18n`
      # quand il est envoyé ; le texte brut est alors tiré du document. Document refusé : 422 (RichTextParams), rien d'écrit.
      def assign_safety_documents(type)
        docs = rich_docs_param(:visitor_type, :safety_doc)
        type.assign_safety_documents(docs) if docs
      end

      def type_params
        submitted = params[:visitor_type]
        # Que flow / flow_rules (ignorés) ou le seul document des consignes (lu par assign_safety_documents).
        return {} if submitted.respond_to?(:keys) && submitted.keys.any? && (submitted.keys - IGNORED_PARAMS - %w[safety_doc]).empty?

        params.expect(visitor_type: [ :send_wifi, :send_policy, :send_safety_docs, :group_visit, :position,
                                      :access_profile, :print_label, :announce_default, :safety_frequency, :questionnaire, :requires_approval,
                                      { name_i18n: Tenant::SUPPORTED_LOCALES, safety_text_i18n: Tenant::SUPPORTED_LOCALES, label_fields: [],
                                        task_templates: [ [ :kind, :required, { label_i18n: Tenant::SUPPORTED_LOCALES } ] ],
                                        document_requests: [ [ :key, :required, { label_i18n: Tenant::SUPPORTED_LOCALES } ] ] } ])
          .tap { |permitted| normalize_tasks!(permitted) }
          .tap { |permitted| normalize_document_requests!(permitted) }
          .tap { |permitted| permitted[:label_fields] = permitted[:label_fields].presence if permitted.key?(:label_fields) } # [] = standard
      end

      # Liste de tâches (VIS-11) : « required » reçu comme booléen, libellés vides retirés ; validée par le modèle.
      def normalize_tasks!(permitted)
        return unless permitted.key?(:task_templates)

        permitted[:task_templates] = Array(permitted[:task_templates]).map do |task|
          { "label_i18n" => task[:label_i18n].to_h.compact_blank, "kind" => task[:kind].to_s,
            "required" => ActiveModel::Type::Boolean.new.cast(task[:required]) == true }
        end
      end

      # Documents demandés avant la visite (VIS-13) : « required » reçu comme booléen, libellés vides retirés.
      def normalize_document_requests!(permitted)
        return unless permitted.key?(:document_requests)

        permitted[:document_requests] = Array(permitted[:document_requests]).map do |request|
          { "key" => request[:key].to_s, "label_i18n" => request[:label_i18n].to_h.compact_blank,
            "required" => ActiveModel::Type::Boolean.new.cast(request[:required]) == true }
        end
      end

      # Site dont le parcours PUBLIÉ est résumé (?site=public_id, sinon le site par défaut de l'entité), ou nil sans site.
      def summary_site_tenant
        @summary_site_tenant ||= begin
          sites = current_tenant.sites.order(:name).to_a # sites de l'entité seulement (un autre site : 404)
          site = params[:site].present? ? sites.find { |candidate| candidate.public_id == params[:site].to_s } : default_site(sites)
          raise ActiveRecord::RecordNotFound if site.nil? && params[:site].present?
          site&.site_tenant_for(current_tenant)
        end
      end

      # Résumé du parcours PUBLIÉ du type (V2-14, décision Axionyx 03/12 00h38) : étapes dans l'ordre servi (Journey::Published,
      # même source que la tablette ; sans version publiée, le parcours actuel du type) et nombre d'aiguillages. Jamais les
      # colonnes flow / flow_rules, plus rendues.
      def journey_summary(type, site_tenant)
        source = Journey::Published.for(type, site_tenant: site_tenant)
        { journey_summary: source.steps, branches: source.document["nodes"].count { |node| node["kind"] == "branch" } }
      end

      def type_json(type, detail: false, site_tenant: nil)
        json = { public_id: type.public_id, key: type.key, name_i18n: type.name_i18n, name: type.name,
                 send_wifi: type.send_wifi, send_policy: type.send_policy, send_safety_docs: type.send_safety_docs,
                 group_visit: type.group_visit,
                 access_profile: type.access_profile, print_label: type.print_label, announce_default: type.announce_default,
                 requires_approval: type.requires_approval,
                 position: type.position, fields_count: type.form_fields.size, task_templates: type.task_templates,
                 safety_text_i18n: type.safety_text_i18n || {},
                 # Éditeur riche (V2 point 15) : document par langue ; un texte d'avant est converti à la lecture.
                 safety_doc: type.safety_documents.transform_values(&:to_h),
                 safety_frequency: type.safety_frequency, questionnaire: type.questionnaire,
                 document_requests: Array(type.document_requests),
                 label_fields: type.label_layout, label_custom: type.label_fields.present?,
                 safety_video: type.safety_video.attached? ? { size: type.safety_video.blob.byte_size } : nil }.merge(journey_summary(type, site_tenant || summary_site_tenant))
        return json unless detail

        json.merge(form_fields: type.form_fields.map { |field| FormFieldsController.field_json(field) },
                   label_logo_unprinted: label_logo_unprinted)
      end

      # Sites de l'entité dont le logo du thème ne peut pas s'imprimer sur l'étiquette (SVG : REC-10) ; l'éditeur le dit
      # quand « Logo du site » est coché, au lieu d'une étiquette qui sort sans logo.
      def label_logo_unprinted
        SiteTenant.where(tenant: current_tenant).includes(:site, logo_attachment: :blob)
                  .select { |site_tenant| site_tenant.logo.attached? && !LabelPdf.printable_logo?(site_tenant.logo) }
                  .map { |site_tenant| site_tenant.site.name }.sort
      end
    end
  end
end
