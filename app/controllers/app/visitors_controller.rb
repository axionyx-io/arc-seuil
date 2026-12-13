# frozen_string_literal: true

module App
  # Carnet d'adresses (VIS-10) : recherche par début de mot du nom, du prénom ou de l'entreprise (3 lettres au moins,
  # Visitor.search_prefix), par nom entier, ou
  # hôte (visiteurs de ses visites ou de son carnet) ; 20 par page ; « réutiliser » ouvre le formulaire de visite
  # prérempli (VIS-01) par l'identifiant public. Portée : VisitorPolicy::Scope. Aucune valeur cherchée n'est
  # journalisée (le paramètre `q` est filtré des journaux).
  class VisitorsController < BaseController
    PER_PAGE = 20
    MAX_PAGE = 500
    MAX_QUERY = 120 # critères tronqués avant normalisation et chiffrement (PC3)

    after_action :verify_policy_scoped, only: :index

    def index
      authorize Visitor
      scope, truncated = policy_scope(Visitor).search_prefix(params[:q].to_s.first(MAX_QUERY))
      scope = by_host(scope, params[:host].to_s.first(MAX_QUERY)) if params[:host].present?
      page = params[:page].to_i.clamp(1, MAX_PAGE)
      visitors = scope.includes(:owner_user).order(updated_at: :desc, id: :desc).offset((page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
      shown = visitors.first(PER_PAGE)
      # Accords SMS actifs de toute la page en une requête (contrôle du code, m-f).
      @sms_summaries = SmsConsent.summaries(shown)
      render json: { visitors: shown.map { |v| visitor_json(v) }, page: page, more: visitors.size > PER_PAGE,
                     per_page: PER_PAGE, total: scope.count, # pagination visible : plage et total
                     narrow: truncated } # début de nom trop courant : préciser la saisie
    end

    def show
      visitor = policy_scope(Visitor).find_by_public_id!(params[:id])
      authorize visitor
      render json: { visitor: visitor_json(visitor, clear_phone: true) }
    end

    # Téléphone de la fiche contact, saisi par l'accueil ou un administrateur : E.164, journalisé
    # ancien → nouveau MASQUÉS (visitor_book.phone_changed) ; vide pour l'effacer. Seule voie d'un numéro de fiche (la borne n'en
    # écrit jamais), donc d'un accord SMS durable hors pré-annonce et import.
    #
    # Décisions d'Axionyx du 02/12 (23h44 et défaut du geste) : rien ne change si le numéro ne change pas (champ vide sans
    # « erase » compris : vider est un geste explicite) ; un NOUVEAU numéro (ou l'effacement) retire l'accord SMS durable
    # (un nouvel accord est requis) ; numéro, retrait et journal en UNE transaction : journal en échec → rien ne change, 422.
    def update
      visitor = policy_scope(Visitor).find_by_public_id!(params[:id])
      authorize visitor, :phone?
      attributes = params.expect(visitor: %i[phone erase])
      raw = attributes[:phone].to_s.strip
      erase = ActiveModel::Type::Boolean.new.cast(attributes[:erase]) == true
      number = raw.empty? ? nil : Seuil::Adapters::Sms::PhoneNumber.e164(raw, default_country_code: Seuil.config.dig(:sms_gateway, :default_country_code))
      if raw.present? && number.nil?
        return render json: { error: "invalid", fields: { "phone" => t("app.visitors.phone_invalid") } }, status: :unprocessable_content
      end

      before = visitor.phone
      if (raw.present? || erase) && before != number
        begin
          change_phone!(visitor, before, number)
        rescue StandardError => e
          # Journal (ou écriture) en échec : la transaction est annulée, rien n'a changé ; message lisible, jamais une 500.
          Rails.logger.error({ event: "visitor.phone_not_saved", error: e.class.name }.to_json)
          return render json: { error: "not_saved", fields: { "phone" => t("app.visitors.phone_not_saved") } }, status: :unprocessable_content
        end
      end
      render json: { visitor: visitor_json(visitor) }
    end

    # Retrait de l'accord SMS durable du contact (rappels des visites suivantes, exercices) par l'accueil, installation
    # interne comprise. L'accord est lu à l'envoi : plus aucun SMS de rappel, même
    # pour une visite déjà créée. Journalisé sans le numéro ; sans accord, rien n'est écrit.
    def sms_consent
      visitor = policy_scope(Visitor).find_by_public_id!(params[:id])
      authorize visitor, :sms_consent?
      SmsConsent.withdraw!(visitor, via: "back_office", subject: visitor)
      render json: { visitor: visitor_json(visitor) }
    end

    # Import d'un carnet depuis l'export d'une autre solution (guide de migration SaaS, Q-L3-17) : `book` vaut
    # « shared » (carnet partagé de l'entité) ou « own » (son carnet personnel) ; sans `apply`, simple aperçu (rien
    # n'est enregistré). Réponse et journal en comptes seulement, jamais une valeur importée.
    def import
      shared = params[:book] == "shared"
      authorize Visitor, shared ? :import_shared? : :import_own?
      apply = ActiveModel::Type::Boolean.new.cast(params[:apply]) == true
      result = AddressBookImport.new(params[:file], owner: shared ? nil : current_user).call(apply: apply)
      return render json: { error: "invalid", details: [ result.fatal ] }, status: :unprocessable_content if result.fatal

      counts = { created: result.created, duplicates: result.duplicates, rejected: result.errors.size }
      Seuil::Audit.record("visitor_book.imported", after: counts.merge(book: shared ? "shared" : "own")) if apply
      render json: counts.merge(applied: apply, errors: result.errors)
    end

    def import_template
      authorize Visitor, :import_own?
      send_data VisitorImport.template_csv, filename: "carnet.csv", type: "text/csv; charset=utf-8"
    end

    private

    # Hôte désigné par son identifiant ou par un mot de son nom (3 lettres au moins) : visiteurs de ses visites
    # dans l'entité et de son carnet personnel (dans la portée de l'acteur).
    def change_phone!(visitor, before, number)
      Visitor.transaction do
        visitor.update!(phone: number)
        Seuil::Audit.record("visitor_book.phone_changed", subject: visitor,
                                                     after: { "from" => SmsConsent.masked(before, current_tenant), "to" => SmsConsent.masked(number, current_tenant) })
        SmsConsent.withdraw_durable!(visitor, via: "phone_change", subject: visitor) if visitor.sms_consent_at.present?
      end
    end

    def by_host(scope, query)
      query = query.to_s.strip
      return scope.none if query.length < 3

      hosts = User.where(login: query.downcase).or(User.where("name LIKE ?", "%#{User.sanitize_sql_like(query)}%")).limit(50).pluck(:id)
      visited = VisitVisitor.joins(:visit).where(visits: { host_user_id: hosts }).select(:visitor_id)
      scope.where(id: visited).or(scope.where(owner_user_id: hosts))
    end

    # `phone` en clair seulement pour la fiche seule (réutilisée par une nouvelle visite) ; jamais dans le carnet ni dans les
    # réponses de modification (contrôle du code, b4).
    def visitor_json(visitor, clear_phone: false)
      json = visitor_fields(visitor)
      clear_phone ? json.merge(phone: visitor.phone) : json
    end

    def visitor_fields(visitor)
      { public_id: visitor.public_id, salutation: visitor.salutation, first_name: visitor.first_name, last_name: visitor.last_name, company: visitor.company,
        job_title: visitor.job_title,
        # Point 2 de la fiche V2 : fiche créée à la borne, gardée après « Appliquer » (historique), rien de fusionné.
        possible_duplicate: visitor.possible_duplicate_of_id.present?,
        email: visitor.email, book: visitor.owner_user_id ? "private" : "shared",
        owner: visitor.owner_user&.name, locale: visitor.locale, sms_consent_at: visitor.sms_consent_at&.iso8601,
        # Accord SMS durable OU d'une visite attendue ou en cours : la fiche propose alors le retrait (m-e).
        # Téléphone de la FICHE (saisi au back-office), montré masqué (décision 23h18) ; la valeur reste pour réutiliser la
        # fiche dans une nouvelle visite.
        phone_masked: SmsConsent.masked(visitor.phone, current_tenant),
        # Téléphone modifiable par cet acteur sur CETTE fiche (même règle que le serveur, VisitorPolicy#phone?).
        can_edit_phone: policy(visitor).phone?,
        # Accords SMS : chaque usage et chaque visite, et l'état d'un retrait (libellés exacts du carnet).
        sms: summary = (@sms_summaries || SmsConsent.summaries([ visitor ])).fetch(visitor.id),
        sms_consent_active: summary[:reminders_at].present? || summary[:visits].any? }
    end
  end
end
