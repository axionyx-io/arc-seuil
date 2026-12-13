# frozen_string_literal: true

module App
  # « Mes notifications » (NOT-05) : préférences de l'utilisateur connecté dans l'entité courante (canal de l'avis
  # d'arrivée, assistant), et hôtes qui lui ont délégué. Ouvert à qui prépare ou voit ses propres visites ; l'assistant
  # est un collaborateur ayant un compte dans l'entité. Chaque changement est journalisé (sans nom).
  class PreferencesController < BaseController
    before_action { authorize Visit, :index? }

    def show
      render json: { preferences: preferences_json(NotificationPreference.for(current_user)) }
    end

    # Corps sans « preferences » : 422 (revue NOT-05, LOW). Deux enregistrements simultanés de la même personne : le
    # second rencontre l'index unique (entité × utilisateur) et reprend une fois sur la ligne créée par le premier.
    def update
      attributes = params[:preferences]
      return invalid(:request_invalid) unless attributes.is_a?(ActionController::Parameters)

      attempts ||= 0
      preference = NotificationPreference.for(current_user)
      before_delegate = preference.delegate_user_id
      preference.email = ActiveModel::Type::Boolean.new.cast(attributes[:email]) != false if attributes.key?(:email)
      if attributes.key?(:teams) # NOT-06 : seulement si Teams est relié pour l'entité (INT-10)
        preference.teams = ActiveModel::Type::Boolean.new.cast(attributes[:teams]) == true
        return invalid(:teams_unavailable) if preference.teams && !teams_available?
      end
      if attributes.key?(:delegate)
        login = attributes[:delegate].to_s.strip.downcase
        preference.delegate_user = login.present? ? User.find_by(login: login) : nil
        preference.delegated_at = preference.delegate_user ? Time.current : nil
        return invalid unless login.blank? || preference.delegate_user
      end
      preference.save!
      audit!(preference, before_delegate)
      render json: { preferences: preferences_json(preference) }
    rescue ActiveRecord::RecordNotUnique
      (attempts += 1) < 2 ? retry : raise
    rescue ActiveRecord::RecordInvalid
      # Seul canal retiré (e-mail et Teams décochés) ou assistant refusé : chacun son message (point 21, 27/11).
      invalid(preference.errors.key?(:email) ? :channel_required : :delegate_invalid)
    end

    # Collègues de l'entité (3 lettres au moins), pour choisir son assistant : nom et service seulement.
    def colleagues
      people = TenantDirectory.new(current_tenant).search(params[:q], limit: 10).reject { |person| person.login == current_user.login }
      render json: { colleagues: people.map { |person| { login: person.login, name: person.name, department: person.department } } }
    rescue Seuil::Adapters::Directory::Base::Unavailable
      render json: { error: "directory_unavailable" }, status: :service_unavailable
    end

    private

    def invalid(reason = :delegate_invalid)
      render json: { error: "invalid", details: [ t("app.preferences.#{reason}") ] }, status: :unprocessable_content
    end

    def audit!(preference, before_delegate)
      changed = preference.saved_changes.keys & %w[email teams]
      Seuil::Audit.record("notification_preference.updated", subject: preference, after: { "fields" => changed }) if changed.any?
      return if before_delegate == preference.delegate_user_id

      Seuil::Audit.record("delegation.revoked", subject: preference, before: { "delegate" => User.find_by(id: before_delegate)&.public_id }) if before_delegate
      Seuil::Audit.record("delegation.granted", subject: preference, after: { "delegate" => preference.delegate_user.public_id }) if preference.delegate_user
    end

    # Teams proposé seulement quand l'intégration est réglée pour l'entité (INT-10) ; une simulation ne l'est jamais en
    # production (jamais de faux « relié »).
    def teams_mode = Seuil::Adapters.describe(:teams, tenant: current_tenant)[:mode]

    def teams_available? = Seuil::Adapters.deliverable?(:teams, tenant: current_tenant)

    def preferences_json(preference)
      delegators = User.where(id: NotificationPreference.delegator_ids(current_user)).order(:name)
      { email: preference.email, teams: preference.teams, teams_available: teams_available?, teams_mode: teams_mode,
        delegate: preference.delegate_user && { login: preference.delegate_user.login, name: preference.delegate_user.name },
        delegators: delegators.map { |user| { login: user.login, name: user.name } } }
    end
  end
end
