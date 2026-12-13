# frozen_string_literal: true

module KioskApp
  # Enregistrement d'une arrivée au kiosque (KIO-04) : visiteur sans rendez-vous, formulaire de son type, hôte.
  # Réponse minimale (KIO-09) : identifiant public du passage, nom de l'hôte, textes du site ; jamais les
  # données saisies. En aperçu (ADM-08), la même réponse est rendue mais la transaction est annulée.
  class CheckInsController < BaseController
    include TenantScoped
    include SignatureParams
    include WalkInAnswers
    include ArrivalResponse
    include ReturningParam

    allow_preview :create, :presence_check
    allow_remote consumes: :create # KIO-14 : l'arrivée consomme la session du téléphone
    before_action :refuse_unannounced_if_expected_only

    def create
      visitor_type = Journey::Listing.find!(params.expect(:visitor_type), chosen_site_tenant)
      arrival = KioskArrival.new(site: current_site, kiosk: current_kiosk, visitor_type: visitor_type,
                                 answers: answers_for(visitor_type),
                                 host_login: TenantDirectory.host_from_token(params[:host], chosen_tenant),
                                 signature: signature_params, participants: params[:participants_count], tasks: task_ids,
                                 safety_viewed: safety_viewed?, photo: photo_params,
                                 sms_consent: ActiveModel::Type::Boolean.new.cast(params[:sms_consent]) == true,
                                 returning: returning_visitor,
                                 # Revue N7 : renvoi après un refus « autre personne », jeton gardé (fiche montrée contrôlée).
                                 new_person: ActiveModel::Type::Boolean.new.cast(params[:new_person]) == true,
                                 # Case des rappels (accord durable) : true, false (montrée et décochée : retrait), ou absente.
                                 sms_reminders: SmsConsent.param(params[:sms_reminders])).call
      notify_host(arrival.check_in)
      render json: arrival_json(arrival.check_in, greeting: arrival.returning.present?), status: :created
    rescue ArrivalRecorder::AlreadyPresent
      journal_refusal("walk_in")
      # Passage déjà ouvert pour cette fiche (URG-01, REC-05) : message neutre à une borne publique, sans heure ni détail ;
      # aucun second passage, badge, Wi-Fi, étiquette ni e-mail (transaction annulée, notify_host jamais appelé).
      render json: { error: "already_present", fields: { "_base" => "already_present" } }, status: :conflict
    rescue ArrivalRecorder::Busy
      render json: { error: "busy", fields: { "_base" => "error" } }, status: :service_unavailable # verrou d'identité occupé
    rescue QrToken::Rejected
      # Jeton « déjà venu·e » échu, modifié ou d'une autre entité (V2-2) : rien n'est enregistré, la tablette recommence.
      render json: { error: "invalid", fields: { "_base" => I18n.t("kiosk.forms.invalid") } }, status: :unprocessable_content
    rescue KioskArrival::Invalid => e
      render json: { error: "invalid", fields: e.errors, other_person: (true if e.other_person) }.compact, status: :unprocessable_content
    rescue ActiveRecord::RecordInvalid
      render json: { error: "invalid", fields: { "_base" => I18n.t("kiosk.forms.invalid") } }, status: :unprocessable_content
    end

    # Contrôle « passage déjà ouvert » dès l'écran d'identité (URG-01, REC-05 ; contrôle d'Axionyx du 29/11 01h24) :
    # la personne déjà présente est refusée AVANT l'hôte, le règlement et sa signature. Même rapprochement que l'arrivée
    # (Visitor.match_shared : nom + e-mail, sinon nom + entreprise), même réponse et même ligne d'audit que le refus final,
    # même limite de débit que l'arrivée. Sinon, avec le type choisi : les faits du chemin (« déjà venu », document dû,
    # V2-14), booléens que /kiosk/policies et /kiosk/safety révélaient déjà (révision de la G5 du 13/11 acceptée le
    # 27/11) ; sans type, 204 sans corps. Rien n'est écrit.
    def presence_check
      identity = params[:identity].is_a?(ActionController::Parameters) ? params[:identity].permit(:first_name, :last_name, :email, :company).to_h : {}
      visitor = identity["last_name"].present? ? Visitor.match_shared(identity.transform_values { |v| v.to_s.first(200) }) : nil
      if visitor && CheckIn.present.exists?(visitor_id: visitor.id, site_id: current_site.id)
        journal_refusal("walk_in")
        return render json: { error: "already_present", fields: { "_base" => "already_present" } }, status: :conflict
      end
      facts = presence_facts
      facts ? render(json: { facts: facts }) : head(:no_content)
    end

    private

    # Faits du chemin calculés par le serveur (V2-14 : « déjà venu », document dû), rendus à la tablette pour qu'elle joue
    # le même chemin que l'arrivée ; booléens seuls. Sans type choisi (ancienne tablette), rien : 204 comme avant.
    def presence_facts
      return nil if params[:visitor_type].blank?

      visitor_type = Journey::Listing.find!(params[:visitor_type], chosen_site_tenant)
      KioskArrival.replay_for(site: current_site, visitor_type: visitor_type, answers: walk_in_answers(visitor_type),
                              remote: Current.kiosk_remote.present?, returning: presence_returning).first.kiosk_facts
    end

    # Fiche « déjà venu » pour les faits du contrôle de présence : un jeton refusé (autre entité, échu, falsifié) est
    # journalisé par ReturningParam et ne vaut rien ici, sans erreur rendue (la tablette continue sans « déjà venu » ;
    # l'arrivée, elle, le refusera). Jamais depuis le téléphone.
    def presence_returning
      Current.kiosk_remote ? nil : dispensing_returning
    rescue QrToken::Rejected
      nil
    end

    # Refus d'un second passage ouvert (URG-01, REC-05 ; G5 finale d'Axionyx du 28/11 22h49) : journalisé dans la
    # chaîne de l'entité choisie, sans nom ni e-mail (site nommé au Journal et à l'export, borne par l'acteur, motif,
    # genre d'arrivée).
    def journal_refusal(kind)
      Seuil::Audit.record("kiosk.walkin_refused", tenant: chosen_tenant, subject: current_site,
                                                  after: { "site" => current_site.public_id, "reason" => "already_present", "kind" => kind })
    end

    # Tâches confirmées à l'écran « tasks » (VIS-11) : rangs « t0 », « t1 »… seulement.
    def task_ids
      Array(params[:tasks]).map(&:to_s).grep(/\At\d{1,2}\z/)
    end

    # Seules les clés des champs du type, en valeurs scalaires, sont lues (jamais de tableau ni d'objet).
    def answers_for(visitor_type)
      answers = params[:answers]
      return {} unless answers.is_a?(ActionController::Parameters)

      answers.permit(*visitor_type.form_fields.map(&:key)).to_h
    end
  end
end
