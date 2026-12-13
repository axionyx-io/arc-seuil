# frozen_string_literal: true

module App
  module Admin
    # Paramètres de l'entité courante (ADM-01) : nom affiché et couleurs de l'entité (ADM-06, KIO-01 ; refonte visuelle
    # 27/11, point 23 : une entité se paramètre par l'écran, comme un client le ferait), langues proposées, langue par
    # défaut, texte de confidentialité par langue ; photo des visiteurs au kiosque (KIO-11, désactivée par défaut).
    # L'identifiant technique (slug) relève de l'exploitation. Entreprise dans les heures des intervenants (STA-05, désactivée par
    # défaut) : la désactiver efface aussitôt les entreprises déjà agrégées. Double authentification obligatoire pour tous
    # les comptes du back-office (SECU-03, 2FA tous comptes, ajout Axionyx 27/11 ; désactivée par défaut) : journalisée comme
    # tout changement (tenant.updated, champ two_factor_required). Pointage des employés au back-office (« Ma présence »,
    # V2-1, décision Q1 : retiré du kiosque, coupé par défaut). Liens publics (Seuil V2 points 7-8, Q7, Axionyx 02/12) :
    # installation interne (aucun lien externe), signature du règlement avant la venue, pass Wallet.
    class TenantsController < BaseController
      include PublishedTextsFreeze
      include RichTextParams
      def show
        authorize current_tenant, :settings?
        render json: { tenant: tenant_json }
      end

      def update
        authorize current_tenant
        before = current_tenant.slice(:name, :colors, :locales, :default_locale, :privacy_text, :privacy_doc, :intranet_visitor_names, :photo_enabled, :contractor_company_stats,
                                     :two_factor_required, :employee_presence_enabled, :internal_install, :policy_presign, :wallet_pass,
                                     :include_purpose, :badge_mode)
        # Décision 23h46 : couleurs de l'entité changées → chaque site encore sans version de tablette fige d'abord ce qui
        # est EN SERVICE (version n°1) ; la tablette ne change qu'à la publication.
        if tenant_params.key?(:colors) && tenant_params[:colors].to_h.compact_blank.transform_values { |v| v.to_s.strip.downcase } != (current_tenant.colors || {})
          current_tenant.site_tenants.each { |site_tenant| KioskPublication.publish_initial!(site_tenant, strict: false) }
        end
        # Gel paresseux de la part « texts » : texte de confidentialité changé → chaque site encore sans
        # version fige d'abord la confidentialité SERVIE ; l'invitation et la tablette ne changent qu'à « Publier ».
        # Contenu riche (V2 point 15) : `privacy_doc` (éditeur riche) remplace `privacy_text` quand il est envoyé ; le texte
        # brut est alors tiré du document (Tenant#assign_privacy_documents). Document refusé : 422, rien d'écrit.
        privacy_docs = rich_docs_param(:tenant, :privacy_doc)
        rich = privacy_docs && Tenant.new(name: current_tenant.name).assign_privacy_documents(privacy_docs)
        if rich
          freeze_served_texts! if rich.privacy_doc.to_h != current_tenant.privacy_doc.to_h || rich.privacy_text.to_h != TextsPart.privacy_texts(current_tenant)
        elsif tenant_params.key?(:privacy_text) &&
              tenant_params[:privacy_text].to_h.to_h { |locale, text| [ locale.to_s, text ] }.slice(*Tenant::SUPPORTED_LOCALES).compact_blank != TextsPart.privacy_texts(current_tenant)
          freeze_served_texts!
        end
        current_tenant.assign_attributes(rich ? tenant_params.except(:privacy_text) : tenant_params)
        current_tenant.assign_attributes(privacy_doc: rich.privacy_doc, privacy_text: rich.privacy_text) if rich
        # VIS-12 (G5 PC2 lot 3) : les noms ne sont publiés que pour les visites créées sous l'option (visits.intranet_names,
        # leurs invitations portent l'information) ; intranet_visitor_names_since garde la date de la dernière activation ;
        # tout changement de l'option resynchronise les annonces déjà publiées.
        names_changed = current_tenant.intranet_visitor_names_changed?
        current_tenant.intranet_visitor_names_since = current_tenant.intranet_visitor_names ? Time.current : nil if names_changed
        # Réglage, effets et journal dans UNE transaction (règle des écrivains V2 : toute écriture avec son journal).
        enroll_now = changed = nil
        Tenant.transaction do
          current_tenant.save!(context: :settings_screen)
          # Revue g1 : couleur de l'entité changée → variantes choisies à la main effacées des brouillons de ses sites.
          current_tenant.site_tenants.each { |site_tenant| KioskLayout.clear_variants!(site_tenant) } if current_tenant.saved_change_to_colors?
          enroll_now = current_tenant.saved_change_to_two_factor_required?(to: true) && close_unenrolled_sessions!
          ContractorHours.forget_all_companies! if current_tenant.saved_change_to_contractor_company_stats?(to: false)
          # V2-13 : quitter le mode « exos » annule les émissions Exos en attente,
          # journalisées (badge.cancelled).
          BadgeLifecycle.cancel_pending_issuances!(reason: "badge_mode") if current_tenant.saved_change_to_badge_mode?(from: "exos")
          # Mise en forme seule changée (privacy_doc) : journalisée comme le texte de confidentialité (même champ affiché).
          changed = before.keys.reject { |k| before[k] == current_tenant[k] }.map { |k| k == "privacy_doc" ? "privacy_text" : k }.uniq
          # Un nom d'entité n'est pas une donnée personnelle : l'ancien et le nouveau sont gardés (revue de sécurité du 27/11, L2).
          after = { "fields" => changed }
          after["name"] = { "from" => before["name"], "to" => current_tenant.name } if changed.include?("name")
          Seuil::Audit.record("tenant.updated", subject: current_tenant, after: after) if changed.any?
        end
        # Après la validation seulement (contrôle de code C-M3) : les jobs ne lisent jamais un réglage annulé ou pas encore
        # validé (mise en file immédiate en ActiveJob 8.1, base de la file distincte).
        IntranetAnnouncements.resync_published! if names_changed
        # Les autres sessions de l'entité relisent le nom (signal sans donnée) : AVANT le retour
        # anticipé de l'enrôlement imposé, pour qu'un renommage enregistré avec l'activation de la 2FA soit annoncé.
        TenantChannel.changed!(current_tenant) if changed.include?("name")
        return render(json: { tenant: tenant_json, enroll_required: true, location: enroll_app_session_path }) if enroll_now

        render json: { tenant: tenant_json }
      end

      private

      # Consigne d'Axionyx du 27/11 15h3x (relecture de sécurité, L1) : une session ouverte avant l'activation de la double
      # authentification n'a jamais vu de code ; celles des comptes de l'annuaire NON enrôlés qui ont un rôle dans
      # l'entité sont fermées (le compte passera par l'enrôlement à sa prochaine connexion). L'administrateur qui active,
      # s'il est un compte de l'annuaire non enrôlé, n'y fait plus exception (L1 restant) : sa
      # session est fermée aussi, dans cette requête, et l'enrôlement imposé l'attend (état intermédiaire, 10 min, comme à
      # la connexion) ; aucune route du back-office avant un code juste. Vrai si sa propre session a été fermée.
      def close_unenrolled_sessions!
        users = User.where(id: RoleAssignment.select(:user_id), source: "ldap").where.not(id: current_user.id).reject(&:otp_enabled?)
        closed = users.sum { |user| user.sessions.delete_all }
        own = current_user.ldap? && !current_user.otp_enabled?
        closed += close_own_session! if own
        Seuil::Audit.record("two_factor.sessions_closed", subject: current_tenant,
                                                          after: { "accounts" => users.size + (own ? 1 : 0), "sessions" => closed, "own_session" => own })
        own
      end

      # Toutes ses sessions (ce poste et les autres) : aucune n'a vu de second facteur.
      def close_own_session!
        # Connexions temps réel fermées APRÈS la validation (appelé dans la transaction du réglage ; rien si elle est annulée).
        sessions = current_user.sessions.to_a
        ActiveRecord.after_all_transactions_commit { sessions.each(&:disconnect_cable!) }
        count = current_user.sessions.delete_all
        cookies.delete(SESSION_COOKIE)
        delete_offline_marker_cookie # (fusion du lot C : nom de l'écrivain O)
        start_two_factor_pending!(current_user, "enroll", App::SessionsController::ENROLL_WINDOW)
        count
      end

      def tenant_params
        @tenant_params ||= begin
          params.expect(tenant: [ :name, :default_locale, :intranet_visitor_names, :photo_enabled, :contractor_company_stats, :two_factor_required,
                                   :employee_presence_enabled, :internal_install, :policy_presign, :wallet_pass, :include_purpose, :badge_mode,
                                   { locales: [], colors: {}, privacy_text: Tenant::SUPPORTED_LOCALES } ])
        rescue ActionController::ParameterMissing
          # Seul le document de confidentialité est envoyé (rich_docs_param le lit à part) : aucun autre réglage.
          raise unless params[:tenant].respond_to?(:key?) && !params[:tenant][:privacy_doc].nil?

          ActionController::Parameters.new.permit!
        end
      end

      def tenant_json
        { public_id: current_tenant.public_id, name: current_tenant.name, colors: current_tenant.colors.is_a?(Hash) ? current_tenant.colors : {},
          locales: current_tenant.locales,
          default_locale: current_tenant.default_locale, privacy_text: current_tenant.privacy_text || {},
          # Éditeur riche (V2 point 15) : document par langue ; un texte d'avant est converti à la lecture (sans réécriture).
          privacy_doc: current_tenant.privacy_documents.transform_values(&:to_h),
          supported_locales: Tenant::SUPPORTED_LOCALES, intranet_visitor_names: current_tenant.intranet_visitor_names,
          photo_enabled: current_tenant.photo_enabled, contractor_company_stats: current_tenant.contractor_company_stats,
          two_factor_required: current_tenant.two_factor_required, employee_presence_enabled: current_tenant.employee_presence_enabled,
          # V2 points 7-8, Q7 : liens publics de l'entité (journalisés comme tout changement, tenant.updated).
          internal_install: current_tenant.internal_install, policy_presign: current_tenant.policy_presign, wallet_pass: current_tenant.wallet_pass,
          # Aucun pass relié sur l'installation (ni Apple, ni Google, ni démonstration) : l'écran le dit (contrôle au geste).
          wallet_available: WalletPass.apple_configured? || WalletPass.google_configured? || WalletPass.simulated?,
          # V2 point 6b : motif dans l'invitation et le rendez-vous, désactivé par défaut (NOT-04).
          include_purpose: current_tenant.include_purpose,
          # V2-13 : badges des visiteurs (aucun, numéro saisi par l'accueil, Exos).
          badge_mode: current_tenant.badge_mode }
      end
    end
  end
end
