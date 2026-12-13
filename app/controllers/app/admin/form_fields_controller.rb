# frozen_string_literal: true

module App
  module Admin
    # Champs du formulaire d'un type de visiteur (ADM-05) : exigence (obligatoire, optionnel, masqué),
    # libellé par langue, ordre ; champs personnalisés texte, liste, case à cocher ou date. Les champs
    # standard (identité) ne se suppriment pas : on les masque. Identifiés par leur clé dans l'URL.
    class FormFieldsController < BaseController
      def self.field_json(field)
        { key: field.key, label_i18n: field.label_i18n, kind: field.kind, requirement: field.requirement,
          position: field.position, options: field.options || [], standard: field.standard? }
      end

      def create
        type = find_type
        authorize type, :update?
        field = type.form_fields.create!(field_params.merge(params.expect(form_field: %i[key kind])))
        Seuil::Audit.record("form_field.created", subject: type, after: { "key" => field.key, "kind" => field.kind })
        render json: { form_field: self.class.field_json(field) }, status: :created
      end

      def update
        type = find_type
        authorize type
        field = type.form_fields.find_by!(key: params[:id])
        unless update_keeping_rules(type, field)
          return render json: { error: "invalid", details: [ t("app.admin.form_fields.used_by_rule") ] }, status: :unprocessable_content
        end
        changed = field.saved_changes.keys - %w[updated_at]
        Seuil::Audit.record("form_field.updated", subject: type, after: { "key" => field.key, "fields" => changed }) if changed.any?
        render json: { form_field: self.class.field_json(field) }
      end

      def destroy
        type = find_type
        authorize type, :update?
        field = type.form_fields.find_by!(key: params[:id])
        if field.standard?
          return render json: { error: "invalid", details: [ t("app.admin.form_fields.standard") ] }, status: :unprocessable_content
        end
        # Champ d'une règle du parcours (ADM-14) : la règle d'abord, sinon l'écran qu'elle sautait réapparaîtrait sans prévenir.
        if type.rule_field?(field.key)
          return render json: { error: "invalid", details: [ t("app.admin.form_fields.used_by_rule") ] }, status: :unprocessable_content
        end
        # Champ d'un aiguillage du parcours (brouillon ou version servie, revue E6 j2) : refusé, type et écran nommés.
        if (uses = Journey::Part.field_uses(type, field.key)).any?
          details = uses.map do |use|
            t("app.admin.form_fields.used_by_journey", type: type.name, step: t("journey.steps.#{use["step"]}", default: use["step"]),
                                                       source: t("app.admin.form_fields.journey_sources.#{use["source"]}"))
          end
          return render json: { error: "used_by_journey", details: details, uses: uses }, status: :unprocessable_content
        end

        Seuil::Audit.record("form_field.deleted", subject: type, before: { "key" => field.key })
        field.destroy!
        head :no_content
      end

      private

      # Champ d'une règle du parcours (ADM-14, revue de code) : le masquer, en changer le type ou retirer
      # l'option que la règle cite la rendrait morte (puis toute modification du type échouerait sans la nommer) ; refusé
      # comme la suppression, rien n'est écrit.
      def update_keeping_rules(type, field)
        kept = true
        FormField.transaction do
          field.update!(field_params)
          next unless type.rule_field?(field.key)

          kept = field.requirement != "hidden" && type.reload.valid?
          raise ActiveRecord::Rollback unless kept
        end
        field.reload unless kept
        kept
      end

      def find_type
        policy_scope(VisitorType).find_by_public_id!(params[:visitor_type_id])
      end

      def field_params
        permitted = params.expect(form_field: [ :requirement, :position, { label_i18n: Tenant::SUPPORTED_LOCALES,
                                                                            options: [ [ :value, { label_i18n: Tenant::SUPPORTED_LOCALES } ] ] } ])
        permitted[:options] = permitted[:options].map(&:to_h) if permitted[:options]
        permitted
      end
    end
  end
end
