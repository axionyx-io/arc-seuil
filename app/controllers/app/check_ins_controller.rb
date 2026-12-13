# frozen_string_literal: true

module App
  # Arrivée et départ au poste d'accueil (REC-04), pour la réception et l'administrateur (badges.manage) :
  # `new` donne les types de visiteurs et leurs champs pour un visiteur sans rendez-vous ; `create` enregistre
  # l'arrivée d'une participation attendue du jour ou d'un visiteur sans rendez-vous ; `departure` clôt un passage.
  # Règlement non signé : 409 avec les règlements à présenter (signature sur la tablette de la réception ou papier,
  # Q-L2-3). Réponse minimale : identifiant du passage et nom de l'hôte.
  class CheckInsController < BaseController
    rescue_from DeskCheckIn::Invalid do |error|
      render json: { error: "invalid", fields: error.errors, details: error.errors.values }, status: :unprocessable_content
    end

    rescue_from DeskCheckIn::PolicyRequired do |error|
      render json: { error: "policy_required",
                     policies: error.policies.map { |p| { id: p.public_id, version: p.version, kind: p.kind, title: p.title, html: p.html } } },
             status: :conflict
    end

    # Passage déjà ouvert pour cette fiche sur ce site (URG-01, REC-05) : avertissement et passage en cours (identifiant
    # public, pour l'ouvrir) ; rien n'est enregistré.
    rescue_from ArrivalRecorder::AlreadyPresent do |error|
      render json: { error: "already_present", details: [ t("app.check_ins.already_present") ], check_in: error.check_in&.public_id },
             status: :conflict
    end

    rescue_from ArrivalRecorder::Busy do
      render json: { error: "busy", details: [ t("app.check_ins.busy") ] }, status: :service_unavailable
    end

    rescue_from DeskCheckIn::TasksRequired do |error|
      render json: { error: "tasks_required", tasks: error.tasks }, status: :conflict
    end

    def new
      authorize CheckIn, :create?
      site_tenant = find_site.site_tenant_for(current_tenant)
      render json: { visitor_types: KioskConfiguration.new(site_tenant).as_json[:visitor_types] }
    end

    def create
      authorize CheckIn, :create?
      # La participation désignée est cherchée d'abord : celle d'une autre entité donne 404, quel que soit le site.
      participation = VisitVisitor.includes(:visitor, visit: %i[visitor_type host_user]).find_by_public_id!(params[:participation]) if params[:participation].present?
      desk = DeskCheckIn.new(site: find_site, signature: signature_params,
                             paper_policy: ActiveModel::Type::Boolean.new.cast(params[:paper_policy]) || false,
                             tasks_confirmed: ActiveModel::Type::Boolean.new.cast(params[:tasks_confirmed]) || false)
      if participation
        desk.arrive_expected!(participation)
      else
        visitor_type = Journey::Listing.find!(params.expect(:visitor_type), find_site.site_tenant_for(current_tenant))
        desk.walk_in!(visitor_type: visitor_type, answers: answers_for(visitor_type), host_login: params[:host],
                      participants: params[:participants_count])
      end
      ArrivalRecorder.after_arrival!(desk.check_in)
      render json: check_in_json(desk.check_in), status: :created
    end

    def departure
      check_in = CheckIn.find_by_public_id!(params[:id])
      authorize check_in, :update?
      desk = DeskCheckIn.new(site: check_in.site).depart!(check_in)
      ArrivalRecorder.after_departure!(desk.check_in)
      render json: check_in_json(desk.check_in)
    end

    # Numéro du badge remis par l'accueil (V2-13, mode « number » de l'entité) : posé ou modifié tant que le visiteur est
    # présent, journalisé ; un numéro déjà porté par un autre présent du site est signalé (noms), jamais refusé.
    def badge_number
      check_in = CheckIn.find_by_public_id!(params[:id])
      authorize check_in, :badge?
      check_in, duplicates = BadgeNumber.set!(check_in, params[:badge_number])
      render json: { badge_number: check_in.badge_number, duplicates: duplicates }
    rescue BadgeNumber::Invalid => e
      render json: { error: "invalid", details: [ t("app.badges.number_errors.#{e.message}", max: BadgeNumber::MAX_LENGTH) ] },
             status: :unprocessable_content
    end

    # Réimpression de l'étiquette par la réception (REC-07) : PDF pour l'impression du poste (navigateur).
    def label
      check_in = CheckIn.find_by_public_id!(params[:id])
      authorize check_in, :update?
      pdf = LabelPdf.new(check_in)
      Seuil::Audit.record("label.printed", subject: check_in, after: { "origin" => "desk", "adapter" => "browser" })
      response.headers["Cache-Control"] = "no-store"
      send_data pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "inline"
    end

    # Photo consentie du visiteur (KIO-11), pour la réception et l'administrateur seulement ; chaque consultation est
    # journalisée ; jamais mise en cache.
    def photo
      check_in = CheckIn.find_by_public_id!(params[:id])
      authorize check_in, :update?
      raise ActiveRecord::RecordNotFound unless check_in.photo.attached?

      Seuil::Audit.record("check_in.photo_viewed", subject: check_in)
      response.headers["Cache-Control"] = "no-store"
      response.headers["X-Content-Type-Options"] = "nosniff"
      send_data check_in.photo.download, filename: "photo.jpg", type: "image/jpeg", disposition: "inline"
    end

    # Accès Wi-Fi d'un visiteur sans adresse e-mail, montré à l'écran de la réception (NOT-03, Q-L2-4).
    def wifi
      check_in = CheckIn.find_by_public_id!(params[:id])
      authorize check_in, :update?
      record = GuestWifi.displayable(check_in)
      raise ActiveRecord::RecordNotFound if record.nil?

      response.headers["Cache-Control"] = "no-store"
      render json: GuestWifi.display_json(record)
    end

    private

    def find_site
      current_tenant.sites.find_by_public_id!(params.expect(:site))
    end

    def answers_for(visitor_type)
      answers = params[:answers]
      return {} unless answers.is_a?(ActionController::Parameters)

      answers.permit(*visitor_type.form_fields.map(&:key)).to_h
    end

    def signature_params
      policies = params[:policies]
      accepted = policies.is_a?(Array) ? policies.select { |p| p.is_a?(ActionController::Parameters) }.map { |p| p.permit(:id, :version).to_h } : []
      { image: params[:signature].is_a?(String) ? params[:signature] : nil, policies: accepted }
    end

    def check_in_json(check_in)
      { check_in: { public_id: check_in.public_id, arrived_at: check_in.arrived_at, left_at: check_in.left_at, origin: check_in.origin,
                    badge_number: BadgeNumber.to_return(check_in) },
        host: { name: check_in.visit.host_user.name } }
    end
  end
end
