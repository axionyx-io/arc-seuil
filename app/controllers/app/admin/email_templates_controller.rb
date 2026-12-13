# frozen_string_literal: true

module App
  module Admin
    # Textes des e-mails sortants de l'entité (ADM-13, V2 point 15, G10), pour les 22 e-mails et par langue : objet
    # (variables en liste blanche) et corps entier dans l'éditeur type Word (contenu riche, blocs obligatoires de
    # l'e-mail) ; l'ancienne introduction et l'ancienne conclusion restent lues tant qu'aucun corps n'est enregistré.
    # Pièces jointes facultatives de l'invitation ; aperçu sur des valeurs d'exemple ; retour au texte par défaut.
    # Valable pour les prochains envois (aucune publication : un e-mail ne passe pas par la tablette).
    # Administrateur (settings.manage) ; chaque modification journalisée.
    class EmailTemplatesController < BaseController
      SAMPLE = { "visitor.first_name" => "Marie", "visitor.name" => "Marie Curie", "host.name" => "David Favre",
                 "site.name" => "Hall", "tenant.name" => nil, "date" => nil }.freeze

      def index
        authorize current_tenant, :settings?
        items = EmailTemplate.order(:template, :locale).to_a
        render json: { templates: EmailTemplate::EDITABLE, locales: current_tenant.locales, variables: EmailTemplate::VARIABLES,
                       variables_by_template: EmailTemplate::EDITABLE.index_with { |t| EmailTemplate.variables_for(t) },
                       blocks: EmailTemplate::EDITABLE.index_with { |t| EmailTemplate.blocks_for(t) },
                       defaults: EmailTemplate::EDITABLE.index_with { |t| default_docs(t, items) },
                       items: items.map { |e| item_json(e) } }
      end

      def upsert
        authorize current_tenant, :settings?
        attributes = template_params
        record = EmailTemplate.find_or_initialize_by(template: attributes[:template], locale: attributes[:locale])
        record.assign_attributes(attributes.except(:template, :locale))
        if params.dig(:email_template, :body_doc).present?
          record.body_doc = body_doc
          record.assign_attributes(intro: nil, outro: nil) # reprises dans le corps (default_doc) : une seule source
        end
        changed = record.changed - %w[id tenant_id created_at updated_at] # colonnes techniques : jamais « champs modifiés » au journal
        return render(json: invalid_json(record), status: :unprocessable_content) unless record.save

        Seuil::Audit.record("email_template.updated", subject: current_tenant,
                                                      after: { "template" => record.template, "locale" => record.locale, "fields" => changed })
        render json: { item: item_json(record) }
      end

      def reset
        authorize current_tenant, :settings?
        record = EmailTemplate.find_by!(template: params.expect(:template).to_s, locale: params.expect(:locale).to_s)
        record.destroy!
        Seuil::Audit.record("email_template.updated", subject: current_tenant,
                                                      after: { "template" => record.template, "locale" => record.locale, "fields" => [ "reset" ] })
        head :no_content
      end

      # Aperçu sur des valeurs d'exemple, sans rien enregistrer ; refusé avec les mêmes erreurs qu'à l'enregistrement.
      def preview
        authorize current_tenant, :settings?
        record = EmailTemplate.new(template_params)
        record.body_doc = body_doc if params.dig(:email_template, :body_doc).present?
        record.validate
        # Un modèle déjà enregistré n'empêche pas son aperçu (unicité de la langue) ; le reste est refusé comme à
        # l'enregistrement, champs compris (revue eb-m2 : un corps refusé à l'aperçu restait en bas, non marqué).
        record.errors.delete(:locale, :taken)
        return render(json: invalid_json(record), status: :unprocessable_content) if record.errors.any?

        values = SAMPLE.merge("tenant.name" => current_tenant.name, "date" => I18n.l(Time.current.in_time_zone(default_site(current_tenant.sites.to_a)&.zone || Time.zone).to_date, format: :long)) # jour du site
        # Mêmes personnes et même site que les blocs rendus par EmailSample : un seul exemple cohérent dans l'aperçu.
        sample = EmailSample::VISITOR
        values = values.merge("visitor.first_name" => sample[:first_name], "visitor.name" => "#{sample[:first_name]} #{sample[:last_name]}",
                              "host.name" => current_user.name, "recipient.name" => current_user.name,
                              "site.name" => current_tenant.sites.order(:id).first&.name || SAMPLE["site.name"])
        values = values.slice(*EmailTemplate.variables_for(record.template), "recipient.name").compact
        # Corps rendu par classes (rich_text.css) : l'aperçu vit dans le back-office, sous CSP sans style en ligne.
        rendered = EmailSample.new(record.template, tenant: current_tenant, user: current_user, locale: record.locale).render
        body = if record.rich?
          RichText::HtmlRenderer.render(record.rich_document, values: values, assets: RichTextAsset.resolver,
                                                              smart_blocks: sample_blocks(record, rendered[:blocks]))
        end
        # Objet affiché : le personnalisé s'il y en a un, sinon l'objet par défaut RÉEL (E-M2), jamais un aperçu sans objet.
        default_subject = rendered[:default_subject]
        render json: { subject: record.render_subject(values) || default_subject, default_subject: default_subject,
                       intro: record.render_part(:intro, values)&.fetch(:html),
                       outro: record.render_part(:outro, values)&.fetch(:html), body: body }
      end

      private

      # Refus : chaque champ refusé (objet, corps) avec SES phrases (l'écran les dit à côté du champ, le marque et y amène,
      # comme la fiche du site ; regeste ba07fed1, relecture2 18:17Z ; revue eb-m1) ; details = les AUTRES phrases,
      # dites en bas de l'écran.
      def invalid_json(record)
        refused = record.refused_fields
        fields = refused.map do |f|
          { "field" => f[:field], "locale" => record.locale, "code" => f[:code], "message" => f[:messages].join(" ") }.compact
        end
        { error: "invalid", details: record.errors.full_messages - refused.flat_map { |f| f[:messages] },
          fields: fields.presence }.compact
      end

      def template_params
        params.expect(email_template: %i[template locale subject intro outro attach_plans attach_policies])
      end

      def item_json(record)
        record.slice(:template, :locale, :subject, :intro, :outro, :attach_plans, :attach_policies, :body_doc)
      end

      # Corps reçu de l'éditeur (JSON) ; validé par le modèle (RichText::Document.parse, blocs obligatoires).
      def body_doc
        raw = params.dig(:email_template, :body_doc)
        raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw
      end

      # Corps proposé par langue : l'enregistré, sinon l'e-mail par défaut (intro/outro existantes converties).
      def default_docs(template, items)
        current_tenant.locales.index_with do |locale|
          item = items.find { |e| e.template == template && e.locale == locale }
          item&.body_doc || EmailTemplate.default_doc(template, locale, intro: item&.intro, outro: item&.outro).to_h
        end
      end

      # Aperçu : chaque bloc obligatoire montré par son nom (le contenu réel dépend de la visite, de l'alerte…).
      # Blocs obligatoires rendus comme dans l'e-mail envoyé (EmailSample : mêmes partiels, données d'exemple dans une
      # transaction annulée) ; à défaut, leur nom (jamais un aperçu vide).
      def sample_blocks(record, real)
        EmailTemplate.blocks_for(record.template).index_with do |kind|
          html = real[kind] || ERB::Util.html_escape(t("app.email_templates.blocks.#{kind}"))
          %(<div class="rt-smart-block rt-smart-block--preview" data-smart-block="#{kind}">#{html}</div>)
        end
      end
    end
  end
end
