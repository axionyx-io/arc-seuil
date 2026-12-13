# frozen_string_literal: true

module App
  module Admin
    # Employés déclarés par site (V2-1, Axionyx 02/12 ; décisions Q1 et E1 d'Axionyx) : liste, déclaration, modification,
    # désactivation, retrait et import CSV/XLSX, pour l'administrateur de l'entité (settings.manage), sur les sites que
    # l'entité dessert. Source de la liste d'urgence indépendante du pointage (CrossTenant::Emergency, kind « staff »).
    # Chaque écriture est journalisée sans le nom (site et identifiant public seulement) ; l'import en comptes seulement.
    class SiteStaffController < BaseController
      before_action { authorize current_tenant, :settings? }

      def index
        sites = current_tenant.sites.order(:name).to_a
        site = params[:site].present? ? find_site : sites.first
        staff = site ? SiteStaff.current.where(site: site).to_a.sort_by { |person| [ person.name.to_s.downcase, person.id ] } : []
        render json: { sites: sites.map { |s| { public_id: s.public_id, name: s.name } }, site: site&.public_id,
                       staff: staff.map { |person| staff_json(person) } }
      end

      def create
        site = find_site(params.dig(:site_staff, :site))
        person = SiteStaff.transaction do # écriture et journal ensemble : si le journal échoue, rien n'est écrit
          SiteStaff.create!(staff_params.merge(site: site)).tap do |created|
            Seuil::Audit.record("site_staff.created", subject: site, after: { "site" => site.public_id, "staff" => created.public_id })
          end
        end
        render json: { staff: staff_json(person) }, status: :created
      end

      def update
        person = SiteStaff.current.includes(:site).find_by_public_id!(params[:id])
        SiteStaff.transaction do
          person.update!(staff_params)
          changed = person.saved_changes.keys - %w[updated_at]
          if changed.any?
            Seuil::Audit.record("site_staff.updated", subject: person.site,
                                                      after: { "site" => person.site.public_id, "staff" => person.public_id, "fields" => changed })
          end
        end
        render json: { staff: staff_json(person) }
      end

      def destroy
        # Retrait doux (URG-06) : la personne quitte la liste et la liste d'urgence vivante ; les évacuations passées la gardent.
        person = SiteStaff.current.includes(:site).find_by_public_id!(params[:id])
        SiteStaff.transaction do
          person.update!(deactivated_at: Time.current)
          Seuil::Audit.record("site_staff.deleted", subject: person.site, after: { "site" => person.site.public_id, "staff" => person.public_id })
        end
        head :no_content
      end

      def import
        site = find_site
        apply = ActiveModel::Type::Boolean.new.cast(params[:apply]) == true
        result = counts = nil
        SiteStaff.transaction do # import appliqué et journal ensemble
          result = SiteStaffImport.new(params[:file], site: site).call(apply: apply)
          next if result.fatal

          counts = { created: result.created, duplicates: result.duplicates, rejected: result.errors.size }
          Seuil::Audit.record("site_staff.imported", subject: site, after: counts.merge(site: site.public_id)) if apply
        end
        return render json: { error: "invalid", details: [ result.fatal ] }, status: :unprocessable_content if result.fatal
        render json: counts.merge(applied: apply, errors: result.errors)
      end

      def import_template
        send_data SiteStaffImport::Reader.template_csv, filename: "employes.csv", type: "text/csv; charset=utf-8"
      end

      private

      # Site de l'entité courante seulement (un site d'une autre entité : 404).
      def find_site(public_id = params[:site])
        current_tenant.sites.find_by_public_id!(public_id)
      end

      def staff_params
        params.expect(site_staff: %i[name department active])
      end

      def staff_json(person)
        { public_id: person.public_id, name: person.name, department: person.department, active: person.active }
      end
    end
  end
end
