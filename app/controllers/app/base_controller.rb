# frozen_string_literal: true

module App
  # Socle du back-office /app (ADR-0009) : session par cookie signé, entité choisie en session,
  # contexte Pundit, journal d'audit. Tout est protégé par défaut.
  class BaseController < ApplicationController
    SESSION_COOKIE = :seuil_session
    # Marqueur de la copie hors ligne de la liste d'urgence (URG-05, DISP-03, Q-L2-9, G5 PC3, GO
    # d'Axionyx du 28/11 12h1x). Le serveur ne pose plus aucune clé : la page génère sa clé AES-GCM (WebCrypto,
    # extractable: false) et la garde en IndexedDB, rattachée à ce marqueur. Le marqueur n'est PAS un secret : HMAC de la
    # session et de l'entité sous une étiquette propre (jamais réversible en clé, sans rapport avec elle) ; il sert
    # seulement à la page et à la page de repli hors ligne à reconnaître la session qui a rangé la copie (sinon : copie et
    # clé effacées). Posé seulement pour une session dont l'entité courante donne droit au PDF, expirant avec la session,
    # lisible par le script de /app, retiré à la déconnexion, à l'expiration ou au refus de la session, au changement
    # d'entité et pour un rôle sans ce droit.
    OFFLINE_ID_COOKIE = :seuil_offline_id
    OFFLINE_ID_LABEL = "seuil/offline-emergency-marker/v3"
    # Chemin « /app » seulement (771910e4) : la page du back-office et la page de repli que son service worker sert
    # sous /app ; jamais envoyé au kiosque, aux pages visiteur /visit ni à l'API.
    OFFLINE_ID_PATH = "/app"
    # Ancien cookie du lot 2 qui portait la clé elle-même (lisible par script) : effacé, de chemin /app comme de chemin
    # « / » (avant le 28/11), partout où le marqueur est posé ou retiré.
    LEGACY_OFFLINE_KEY_COOKIE = "seuil_offline_key"

    layout "app"

    before_action :authenticate_user!
    before_action :require_tenant!
    before_action :refuse_writes_while_suspended!
    # Chaque action doit avoir autorisé explicitement (Pundit) ; les contrôleurs de liste ajoutent
    # verify_policy_scoped pour leur action index.
    after_action :verify_authorized

    helper_method :current_user, :current_tenant, :sso_enabled?

    # Saisie refusée par une validation : 422 avec les messages traduits (formulaires Vue).
    rescue_from ActiveRecord::RecordInvalid do |error|
      render json: { error: "invalid", details: error.record.errors.full_messages }, status: :unprocessable_content
    end

    private

    # Nom d'une ligne qui représente un groupe dans les PDF de sécurité (URG-05, URG-06 ; audit neutre du 26/11).
    def group_name(name, people) = people.to_i > 1 ? t("emergency_pdf.group", name: name, count: people) : name

    # Nom d'une ligne des PDF d'urgence, avec le numéro de la visite masqué et sa source (décision 23h18).
    def roster_name(row)
      name = group_name(row.visitor_name, row.people)
      row.phone_masked ? "#{name}\n#{t("emergency_pdf.phone_#{row.phone_source}", number: row.phone_masked)}" : name
    end

    def current_user
      Current.user
    end

    def current_tenant
      Current.tenant
    end

    def pundit_user
      @pundit_user ||= AuthContext.new(current_user, current_tenant)
    end

    def authenticate_user!
      session_record = Session.authenticate(cookies.signed[SESSION_COOKIE])
      if session_record.nil? || !session_record.user.active
        # Se connecter n'est pas une erreur (refonte visuelle du 27/11) : une première arrivée ne reçoit aucun message ;
        # une session qui avait été ouverte et a pris fin reçoit une information, affichée dans la carte de connexion.
        had_session = cookies.signed[SESSION_COOKIE].present?
        cookies.delete(SESSION_COOKIE)
        delete_offline_marker_cookie
        flash[:info] = t("app.sessions.expired") if had_session && !pending_two_factor_user("enroll")
        # Enrôlement imposé en attente (administrateur non enrôlé qui vient d'exiger la 2FA) : la
        # requête suivante mène à l'enrôlement, jamais à une route du back-office.
        return redirect_to(pending_two_factor_user("enroll") ? enroll_app_session_path : new_app_session_path)
      end

      Current.session = session_record
      Current.user = session_record.user
      Current.tenant = session_record.tenant if session_record.tenant&.active
    end

    # Entité suspendue par la facturation (point d'extension :billing, édition Cloud ; G5 Axionyx du 14/11 10h09) : la
    # suspension bloque ce qui AJOUTE ou ÉTEND (création, modification de configuration), jamais ce qui RETIRE un accès,
    # efface une donnée personnelle ou sert la sécurité des personnes :
    # - sécurité des personnes (contrôleurs entiers) : urgence, évacuation, appel nominal, et ce qui tient la liste
    #   d'urgence juste (arrivée et départ au poste d'accueil, badges, présence des employés, employés déclarés par site
    #   (V2-1)), alertes de la liste de
    #   surveillance ; plus la session, la connexion unique (SSO) et le choix d'entité ;
    # - retraits : toute suppression (DELETE : badge, jeton d'API, rôle, correspondance de groupe, webhook, fournisseur
    #   ou domaine SSO…) et les révocations déclarées dans SUSPENSION_REVOCATIONS (tablette volée) ;
    # - effacement d'une personne (RGPD-04), droit à honorer même suspendu.
    # Le kiosque et l'API ne sont pas suspendus (ils tiennent la liste d'urgence). Sans moteur Cloud, rien n'est
    # suspendu. Garde : spec/requests/app/suspension_guard_spec.rb classe chaque route d'écriture de /app.
    SUSPENSION_SAFETY = %w[
      app/emergency app/evacuations app/roll_calls app/check_ins app/badges app/employee_presence app/watchlist_alerts
      app/sessions app/sso app/tenant_selections app/admin/site_staff
    ].freeze
    SUSPENSION_ERASURE = %w[app/admin/data_subjects].freeze
    # Synchronisation de l'annuaire à la demande : elle retire les accès des personnes parties de l'annuaire.
    SUSPENSION_REVOCATIONS = { "app/kiosks" => %w[revoke], "app/admin/directory_syncs" => %w[create] }.freeze
    # Actions de sécurité des personnes dans un contrôleur autrement suspendu : ajouter une personne interdite à la liste
    # de surveillance.
    SUSPENSION_SAFETY_ACTIONS = { "app/watchlist_entries" => %w[create] }.freeze
    # Seule une personne INTERDITE s'ajoute sous suspension, jamais un VIP (revue Axionyx de 15721e6).
    SUSPENSION_SAFETY_PARAMS = { "app/watchlist_entries" => [ "watchlist_entry", "kind", "banned" ] }.freeze
    # Désactivation par mise à jour (revue Axionyx C17) : un PATCH ou PUT dont le corps ne fait QUE désactiver
    # (webhook « active: false », fournisseur SSO « enabled: false ») retire un accès ; tout autre champ reste suspendu.
    SUSPENSION_DISABLES = { "app/admin/webhooks" => %w[webhook active], "app/admin/sso_providers" => %w[sso_provider enabled] }.freeze

    def refuse_writes_while_suspended!
      return if request.get? || request.head? || request.delete? || suspension_exempt?
      return unless Current.tenant && Seuil::Extensions.for(:billing).suspended?(Current.tenant)

      render json: { error: "suspended", details: [ t("app.suspended") ] }, status: :payment_required
    end

    def suspension_exempt?
      SUSPENSION_SAFETY.include?(controller_path) || SUSPENSION_ERASURE.include?(controller_path) ||
        SUSPENSION_REVOCATIONS.fetch(controller_path, []).include?(action_name) ||
        (SUSPENSION_SAFETY_ACTIONS.fetch(controller_path, []).include?(action_name) && safety_params?) || disabling_only?
    end

    def safety_params?
      key, field, value = SUSPENSION_SAFETY_PARAMS[controller_path]
      key.nil? || params.dig(key, field).to_s == value
    end

    def disabling_only?
      key, field = SUSPENSION_DISABLES[controller_path]
      return false unless key && action_name == "update"

      body = request.request_parameters.except("format")
      # Rien dans la chaîne de requête non plus (revue Axionyx de 15721e6 : ?rotate_secret=1 passait).
      request.query_parameters.except("format").empty? && body.keys == [ key ] && body[key].is_a?(Hash) && body[key].keys == [ field ] &&
        ActiveModel::Type::Boolean.new.cast(body[key][field]) == false
    end

    # Site ouvert par défaut sur un écran à choix de site : celui que l'entité a marqué « site par défaut », sinon le
    # premier (présents, registre, urgence, colis, aperçu d'étiquette ; écran Colis du 16/11 qui ouvrait le premier site).
    def default_site(sites)
      sites.find { |s| s.site_tenant_for(current_tenant).site_settings.default_site } || sites.first
    end

    def require_tenant!
      return if Current.tenant

      tenants = CrossTenant::Authentication.tenants_for(Current.user)
      if tenants.one?
        select_tenant!(tenants.first)
      else
        redirect_to app_tenant_selections_path
      end
    end

    def select_tenant!(tenant)
      # Les abonnements temps réel ont été autorisés pour l'entité précédente : ils sont fermés (G5 PC1).
      Current.session.disconnect_cable! if Current.session.tenant_id && Current.session.tenant_id != tenant.id
      delete_offline_marker_cookie # le marqueur dépend de l'entité : la page de la nouvelle entité en reçoit un autre, donc une autre clé
      Current.session.update!(tenant: tenant)
      Current.tenant = tenant
      Seuil::Audit.record("session.tenant_selected", subject: Current.session)
    end

    def write_offline_marker_cookie
      marker = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key(OFFLINE_ID_LABEL, 32),
                                       "#{Current.session.id}:#{Current.tenant.id}")
      cookies[OFFLINE_ID_COOKIE] = { value: marker, path: OFFLINE_ID_PATH, httponly: false, secure: request.ssl?, same_site: :strict,
                                     expires: Current.session.expires_at }
      expire_legacy_offline_key_cookie
    end

    def delete_offline_marker_cookie
      cookies.delete(OFFLINE_ID_COOKIE, path: OFFLINE_ID_PATH)
      expire_legacy_offline_key_cookie
    end

    # Ancienne clé du lot 2, de chemin « /app » et « / » : en-têtes à part, le bocal de cookies de Rails n'en garde
    # qu'un par nom.
    def expire_legacy_offline_key_cookie
      [ OFFLINE_ID_PATH, "/" ].each do |path|
        response.delete_cookie(LEGACY_OFFLINE_KEY_COOKIE, path: path, secure: request.ssl?, same_site: :strict)
      end
    end

    # Une entité au moins propose la connexion unique (INT-09) : la page de connexion montre alors son formulaire.
    def sso_enabled?
      @sso_enabled = CrossTenant::SsoProviders.any_enabled? unless defined?(@sso_enabled)
      @sso_enabled
    end

    # État intermédiaire entre le mot de passe et le second facteur (SessionsController : aussi posé
    # par l'activation de la 2FA pour l'administrateur non enrôlé) : dans la session Rails (cookie chiffré et signé), court,
    # sans aucune session du back-office.
    def start_two_factor_pending!(user, kind, window)
      clear_two_factor_pending!
      session[:otp_pending_user_id] = user.id
      session[:otp_pending_kind] = kind
      session[:otp_pending_until] = window.from_now.to_i
      session[:otp_enroll_secret] = ROTP::Base32.random if kind == "enroll"
    end

    def clear_two_factor_pending!
      %i[otp_pending_user_id otp_pending_kind otp_pending_until otp_enroll_secret].each { |key| session.delete(key) }
    end

    # Compte en attente de son second facteur, pour CETTE étape (code ou enrôlement) et dans le délai ; sinon nil.
    def pending_two_factor_user(kind)
      id = session[:otp_pending_user_id]
      return nil if id.nil? || session[:otp_pending_until].to_i < Time.current.to_i
      return nil unless session[:otp_pending_kind] == kind
      return nil if kind == "enroll" && session[:otp_enroll_secret].blank?

      User.find_by(id: id, source: %w[local ldap], active: true)
    end

    def write_session_cookie(token)
      delete_offline_marker_cookie # nouvelle session : aucun marqueur (donc aucune clé) de la précédente ne survit
      cookies.signed[SESSION_COOKIE] = { value: token, httponly: true, secure: request.ssl?, same_site: :lax,
                                         expires: Session::TTL.from_now }
    end
  end
end
