# frozen_string_literal: true

module App
  # Connexion / déconnexion du back-office (SECU-03). Formulaire rendu côté serveur : pas de
  # JavaScript nécessaire pour se connecter, politique CSP stricte conservée.
  # Entre le mot de passe et le second facteur (compte de secours ; compte de l'annuaire dont une entité exige la double
  # authentification, 2FA tous comptes, ajout Axionyx 27/11), AUCUNE session : seul un état intermédiaire dans la session
  # Rails (cookie chiffré et signé), court (5 min pour le code, 10 min pour l'enrôlement), qui n'ouvre aucune route de
  # /app ni de /api. L'enrôlement garde son secret en attente dans ce même état ; rien n'est écrit avant un code juste.
  class SessionsController < BaseController
    OTP_WINDOW = 5.minutes
    ENROLL_WINDOW = 10.minutes

    skip_before_action :authenticate_user!, :require_tenant!
    # Magasin des limites indisponible (échec fermé) : seul le compte local de secours passe (verrou durable en base
    # principale) ; tout autre compte reçoit le 429 habituel.
    before_action :refuse_without_rate_limits, only: %i[create verify_otp confirm_enrollment]
    skip_after_action :verify_authorized

    def new
      return redirect_to(app_root_path) if Session.authenticate(cookies.signed[SESSION_COOKIE])

      delete_offline_marker_cookie
    end

    def create
      result = login_service.call(login: session_params[:login], password: session_params[:password])
      password_judged!(result)
      case result.status
      when :success
        Rack::Attack.reset_login_counters!(login: session_params[:login], ip: request.remote_ip)
        write_session_cookie(result.token)
        redirect_to app_root_path, notice: t("app.sessions.welcome", name: result.user.name)
      when :otp_required
        start_two_factor_pending!(result.user, "otp", OTP_WINDOW)
        redirect_to otp_app_session_path
      when :enrollment_required
        start_two_factor_pending!(result.user, "enroll", ENROLL_WINDOW)
        redirect_to enroll_app_session_path
      else
        flash.now[:alert] = failure_message(result)
        render :new, status: :unprocessable_content
      end
    end

    def otp
      return redirect_to(new_app_session_path) unless pending_two_factor_user("otp")

      render :otp
    end

    def verify_otp
      user = pending_two_factor_user("otp")
      return code_not_judged! && redirect_to(new_app_session_path, alert: t("app.sessions.failures.otp_expired")) unless user

      result = login_service.verify_otp(user, params[:code])
      code_not_judged! if result.success?
      if result.success?
        clear_two_factor_pending!
        Rack::Attack.reset_login_counters!(login: user.login, ip: request.remote_ip)
        write_session_cookie(result.token)
        redirect_to app_root_path, notice: t("app.sessions.welcome", name: user.name)
      else
        flash.now[:alert] = failure_message(result)
        render :otp, status: :unprocessable_content
      end
    end

    # Enrôlement imposé (compte de l'annuaire, réglage de l'entité) : QR et clé du secret en attente, puis un code.
    def enroll
      @user = pending_two_factor_user("enroll")
      return redirect_to(new_app_session_path, alert: t("app.sessions.failures.otp_expired")) unless @user

      no_store!
      render_enroll
    end

    # Code juste : secret et codes de secours enregistrés, session ouverte ; les codes de secours sont montrés ICI, une
    # seule fois (réponse no-store), jamais gardés en clair.
    def confirm_enrollment
      @user = pending_two_factor_user("enroll")
      return code_not_judged! && redirect_to(new_app_session_path, alert: t("app.sessions.failures.otp_expired")) unless @user

      no_store!
      result, @backup_codes = login_service.confirm_enrollment(@user, session[:otp_enroll_secret], params[:code])
      code_not_judged! if result.success?
      if result.success?
        clear_two_factor_pending!
        Rack::Attack.reset_login_counters!(login: @user.login, ip: request.remote_ip)
        write_session_cookie(result.token)
        render :backup_codes
      else
        flash.now[:alert] = failure_message(result)
        render_enroll(status: :unprocessable_content)
      end
    end

    def destroy
      if (record = Session.authenticate(cookies.signed[SESSION_COOKIE]))
        Current.user = record.user
        Seuil::Audit.record("session.logout", tenant: nil, subject: record)
        record.disconnect_cable!
        record.destroy
      end
      cookies.delete(SESSION_COOKIE)
      # Copie hors ligne de la liste d'urgence (Q-L2-9) : copie et clé non extractible effacées par la page avant
      # l'envoi du formulaire et par la page de connexion ; sans le marqueur, la page de repli efface tout (jamais
      # Clear-Site-Data « storage », qui viderait aussi le kiosque).
      delete_offline_marker_cookie
      reset_session
      redirect_to new_app_session_path, notice: t("app.sessions.signed_out")
    end

    private

    def session_params
      params.fetch(:session, {}).permit(:login, :password)
    end

    # Mot de passe jugé (SECU-08) : la place réservée par Rack::Attack (Seuil::LoginFailures.reserve!, adresse et compte)
    # reste prise pour un ÉCHEC ; elle est rendue pour un mot de passe juste (succès, code ou enrôlement attendu), un
    # annuaire en panne ou un compte suspendu dont le mot de passe était juste. Un succès complet efface en plus les
    # échecs du compte (reset_login_counters!).
    def password_judged!(result)
      return if result.failure? && !%w[directory_unavailable two_factor_suspended].include?(result.reason.to_s)

      Seuil::LoginFailures.release!("app/login/ip", request.remote_ip)
      Seuil::LoginFailures.release!("app/login/login", session_params[:login].to_s.strip.downcase)
    end

    # Code juste, ou demande sans code en attente : la place réservée pour l'adresse (app/otp/ip) est rendue ; un code
    # faux la garde. Vrai (pour s'enchaîner).
    def code_not_judged!
      Seuil::LoginFailures.release!("app/otp/ip", request.remote_ip)
      true
    end

    # Message d'un échec. Suspension de la double authentification (point 5, G3) : heure de fin dans le fuseau du site de
    # la première entité du compte (défaut Europe/Zurich), et si des administrateurs ont été prévenus par e-mail (le compte
    # suspendu, lui, ne reçoit pas l'alerte, ADR-0029).
    def failure_message(result)
      return t("app.sessions.failures.#{result.reason}") unless result.reason.to_s == "two_factor_suspended" && result.user

      user = result.user
      tenants = CrossTenant::Authentication.tenants_for(user).to_a
      zone = tenants.first&.sites&.order(:name)&.first&.zone || ActiveSupport::TimeZone["Europe/Zurich"]
      until_at = (user.locked_at + User::DIRECTORY_SUSPENSION).in_time_zone(zone).strftime("%H:%M")
      notified = tenants.any? { |tenant| ActsAsTenant.with_tenant(tenant) { TenantAdmins.emails(tenant, except: user).any? } }
      t("app.sessions.failures.two_factor_suspended#{'_notified' if notified}", until: until_at)
    end

    def refuse_without_rate_limits
      return unless request.env[Seuil::LoginFailures::UNAVAILABLE_ENV]

      account = case action_name
      when "create" then User.find_by(login: session_params[:login].to_s.strip.downcase, source: "local")
      when "verify_otp" then pending_two_factor_user("otp")
      end
      return if account&.local?

      env = request.env.merge("rack.attack.matched" => "app/login/ip", "rack.attack.match_data" => { period: Seuil::LoginFailures.period })
      status, headers, body = Rack::Attack.throttled_responder.call(Rack::Attack::Request.new(env))
      headers.each { |name, value| response.headers[name] = value }
      self.status = status
      self.response_body = body
    end

    def login_service
      Authentication::Login.new(ip: request.remote_ip, user_agent: request.user_agent)
    end

    def render_enroll(status: :ok)
      @secret = session[:otp_enroll_secret]
      @qr = QrImage.data_uri(Authentication::Totp.provisioning_uri(@user, @secret))
      render :enroll, status: status
    end

    def no_store!
      response.headers["Cache-Control"] = "no-store"
    end
  end
end
