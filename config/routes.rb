# frozen_string_literal: true

Rails.application.routes.draw do
  # Sonde de santé (DISP-06) : 200 si l'application démarre.
  get "up" => "rails/health#show", as: :rails_health_check
  get "up/jobs" => "ops/jobs_health#show", as: :jobs_health_check # DISP-06 : jeton d'exploitation (SEUIL_OPS_TOKEN)
  post "csp-reports" => "ops/csp_reports#create", as: :csp_reports # SECU-02 : violations de la CSP (journal assaini)
  # Lot du 11/12, item 16 : onglet de l'assistant resté ouvert après la remise → « déjà affichées » (410), seulement si
  # l'assistant a posé /config/installed (sinon 404 inchangé).
  constraints(->(_) { InstallHandedOverController.installed? }) do
    match "install", to: "install_handed_over#show", via: %i[get post], as: nil
    match "install/*rest", to: "install_handed_over#show", via: %i[get post], as: nil, format: false
  end

  # Back-office : administrateurs, réceptionnistes, sécurité, hôtes (AD/LDAP ou compte de secours).
  namespace :app do
    resource :session, only: %i[new create destroy] do
      get :otp
      post :verify_otp
      # Enrôlement imposé au TOTP d'un compte de l'annuaire (SECU-03, 2FA tous comptes, ajout Axionyx 27/11).
      get :enroll
      post :confirm_enrollment
    end
    # Connexion unique OIDC par entité (INT-09) : départ par l'adresse professionnelle, retour du fournisseur.
    post "sso", to: "sso#create", as: :sso
    get "sso/callback", to: "sso#callback", as: :sso_callback
    post "sso/saml/acs", to: "sso#saml_acs", as: :sso_saml_acs
    post "sso/saml/finish", to: "sso#saml_finish", as: :sso_saml_finish
    resources :tenant_selections, only: %i[index create]
    # Contexte de la barre du haut relu sans recharger (ADM-01) : nom de l'entité de la session.
    get "context", to: "home#context", as: :context
    resources :kiosks, only: %i[index create update] do
      post :activation_code, on: :member
      post :revoke, on: :member
    end
    resources :api_tokens, only: %i[index create destroy]
    resources :visits, only: %i[index show new create update destroy] do
      post :invitation, on: :member
      post :visitor_link, on: :member # lien /visit/:token d'un visiteur, depuis la fiche
      get "documents/:document_id", on: :member, action: :document, as: :document # VIS-13
      post :import, on: :collection
      get :import_template, on: :collection
    end
    resources :hosts, only: :index
    # Préférences de notification et assistant (NOT-05) : celles de l'utilisateur connecté, dans l'entité courante.
    resource :preferences, only: %i[show update] do
      get :colleagues
    end
    # Propositions « Corrections du visiteur » de la borne (point 2 de la fiche V2) : appliquer ou ignorer, jamais seules.
    resources :visitor_corrections, only: :index do
      member do
        post :apply
        post :ignore
      end
    end
    resources :visitors, only: %i[index show update] do
      # Retrait de l'accord SMS durable du contact par l'accueil, journalisé.
      delete :sms_consent, on: :member
      post :import, on: :collection # guide de migration SaaS (Q-L3-17) : aperçu, puis application
      get :import_template, on: :collection
    end
    # Liste de surveillance de l'entité (SEC-01, SEC-03) : watchlist.manage seulement, chaque lecture journalisée.
    resources :watchlist_entries, path: "watchlist", only: %i[index show create update destroy] do
      post :review, on: :member
    end
    # Alertes de la liste de surveillance (SEC-02) : lecture journalisée, levée ou confirmation.
    resources :watchlist_alerts, only: %i[index show] do
      post :clear, on: :member
      post :confirm, on: :member
    end
    # Statistiques de l'entité (STA-01 à 03) : tableau de bord et export CSV des agrégats.
    resource :statistics, only: :show do
      get :contractors # STA-05 : heures des intervenants par entreprise (JSON, CSV)
    end
    resources :scheduled_exports, only: %i[index create destroy] do # STA-06
      post :send_now, on: :member # envoi anticipé, instance de démonstration seulement
    end
    get "export_links", to: "export_links#show", as: :export_link, defaults: { format: :csv } # STA-06 : jeton en ?token= (filtré des journaux)
    # Journal d'audit de l'entité (ADM-10) : lecture filtrée, export CSV, état de la chaîne d'empreintes.
    resources :audit_events, only: :index do
      get :verification, on: :collection
    end
    resource :registry, only: :show, controller: "registry"
    get "registry/paper", to: "paper_registers#show", as: :paper_register, defaults: { format: :pdf } # DISP-04
    resource :presence, only: :show, controller: "presence"
    resource :emergency, only: :show, controller: "emergency"
    resources :invitations, only: %i[index show] do # INT-11, VIS-15
      post :dismiss, on: :member
    end
    resources :approvals, only: :index do # VIS-16
      post :approve, on: :member
      post :refuse, on: :member
    end
    resources :evacuations, only: :create do
      patch "end", on: :member, action: :finish, as: :end
      get :report, on: :member # URG-06
      post :sms, on: :member # URG-07
      resource :roll_call, only: :show
      post "roll_call/marks", to: "roll_calls#mark", as: :roll_call_marks
      delete "roll_call/marks/:check_in", to: "roll_calls#unmark", as: :roll_call_mark
    end
    resources :check_ins, only: %i[new create] do
      post :departure, on: :member
      patch :badge_number, on: :member # V2-13 : numéro de badge saisi par l'accueil
      resource :badge, only: %i[create destroy]
      get :label, on: :member
      get :wifi, on: :member
      get :photo, on: :member
    end
    # Présence des employés (OPT-02) : pointage depuis le back-office seulement, si l'entité l'a activé (V2-1, décisions
    # Q1 et M4 : plus de pointage au kiosque, plus de QR personnel).
    resource :employee_presence, only: :show, controller: "employee_presence" do
      post :arrive
      post :leave
    end
    # Colis reçus à l'accueil (OPT-01) : enregistrement, remise signée, retour au transporteur.
    resources :parcels, only: %i[index create] do
      get :recipients, on: :collection
      post :collect, on: :member
      post :return, on: :member, action: :return_to_carrier
      get :label_photo, on: :member
      get :signature, on: :member
    end

    # Paramétrage de l'entité (ADM-01 à 08) : JSON pour l'application Vue du back-office.
    namespace :admin do
      resource :tenant, only: %i[show update]
      resource :directory_sync, only: %i[show create]
      resource :integrations, only: :show
      resources :demo_invitations, only: :create # VIS-15 simulé, instance de démonstration seulement
      resource :demo_outage, only: :update # INT-02, INT-03 : panne simulée, instance de démonstration seulement
      resources :webhooks, only: %i[index create update destroy] do # INT-08
        post :check_signature, on: :member # essai de signature
      end
      resources :notifications, only: :index
      resources :sites, only: %i[index show create update destroy] do
        get :plan, on: :member
        get :theme_asset, on: :member
        post :wifi_passphrase, on: :member
        post :activate_wifi_passphrase, on: :member
        post :copy_settings, on: :member # ADM-15
      end
      resources :hosts, only: :index
      # Employés déclarés par site (V2-1, décisions Q1 et E1) : source de la liste d'urgence indépendante du pointage.
      resources :site_staff, only: %i[index create update destroy] do
        post :import, on: :collection
        get :import_template, on: :collection
      end
      # Rôles de l'entité (ADM-09) : la clé du rôle sert d'identifiant ; attributions désignées par compte et rôle.
      resources :roles, only: %i[index create update destroy]
      resources :role_assignments, only: :create
      delete "users/:user_id/roles/:id", to: "role_assignments#destroy", as: :user_role
      post "users/:user_id/unlock", to: "rescue_unlocks#create", as: :user_unlock
      post "users/:user_id/reset_two_factor", to: "two_factor_resets#create", as: :user_reset_two_factor
      resources :group_role_mappings, only: %i[create destroy]
      # Fournisseur OIDC de l'entité et ses domaines prouvés (INT-09) : roles.manage ET toutes les permissions.
      resource :sso_provider, only: %i[show update destroy], controller: "sso_providers" do
        post :refresh
        resources :domains, only: %i[create destroy], controller: "sso_domains" do
          post :verify, on: :member
        end
      end
      resources :previews, only: :create
      resources :kiosk_design_sessions, only: :create # tablette simulée du Studio (V2-17/18)
      resources :kiosk_releases, only: %i[index create update destroy] do # publication de la tablette (V2-18)
        post :restore, on: :member # retour arrière : republie une copie d'une version servie
      end
      resource :kiosk_layout, only: %i[show update] # brouillon de la mise en page de la tablette (V2-17)
      # Onglet « Parcours » du Studio (V2-14, ADR-0032) : brouillon du parcours de chaque type (:id = type de visiteur).
      resources :journeys, only: :index do
        member do
          put :draft
          patch :draft
          post :validate
          get :versions
          get "versions/:version", action: :version, as: :version
          post :restore
        end
      end
      # Droit d'accès et d'effacement d'une personne (RGPD-04).
      resources :data_subjects, only: %i[index destroy] do
        get :export, on: :member
      end
      # Conservation des données (ADM-12, RGPD-01/02) : la clé est le type de donnée.
      resources :retention_rules, only: %i[index update], param: :data_type do
        post :purge, on: :collection
      end
      # Textes des e-mails de l'entité (ADM-13) : un enregistrement par gabarit et par langue.
      get "email_templates", to: "email_templates#index"
      put "email_templates", to: "email_templates#upsert"
      delete "email_templates", to: "email_templates#reset"
      post "email_templates/preview", to: "email_templates#preview"
      # Contenu riche (V2 point 15, ADR-0030) : images de l'éditeur, aperçu rendu par le serveur.
      post "rich_text/assets", to: "rich_texts#create_asset", as: :rich_text_assets
      get "rich_text/assets/:id", to: "rich_texts#show_asset", as: :rich_text_asset
      post "rich_text/preview", to: "rich_texts#preview", as: :rich_text_preview
      resources :policies, only: %i[index show create update] do
        get :pdf, on: :member
        get :document, on: :member
        post :restore, on: :member # N5 : remettre en vigueur = nouvelle version (geste réel du 02/12)
      end
      resources :visitor_types, only: %i[index show create update destroy] do
        resources :form_fields, only: %i[create update destroy]
        # Vidéo des consignes de sécurité (KIO-12).
        post :safety_video, on: :member, action: :attach_safety_video
        delete :safety_video, on: :member, action: :remove_safety_video
        post :duplicate, on: :member # modèle de parcours (ADM-15)
        post :apply_template, on: :member # modèle appliqué à un type existant (ADM-15)
        get :label_preview, on: :member # modèle d'étiquette (REC-10)
      end
    end
    root to: "home#show"
  end

  # Service worker du back-office (URG-05, DISP-03), portée /app : liste d'urgence hors ligne seulement.
  get "app/service-worker" => "app/service_workers#show", as: :app_service_worker, defaults: { format: :js }

  # Manifeste PWA du kiosque (CDC §8.3) ; service worker ci-dessous (KIO-15).
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # Service worker du kiosque (KIO-15), portée /kiosk/ : fichiers statiques seulement.
  get "kiosk/service-worker" => "kiosk_app/service_workers#show", as: :kiosk_service_worker, defaults: { format: :js }

  # Kiosque (tablette) : espace cloisonné authentifié par le jeton d'appareil (SECU-05).
  scope "/kiosk", module: :kiosk_app, as: :kiosk do
    get "activate", to: "activations#new", as: :activation
    post "activate", to: "activations#create"
    get "state", to: "home#state"
    get "theme", to: "themes#show"
    get "theme/asset", to: "themes#asset", as: :theme_asset
    get "preview/:token", to: "previews#show", as: :preview
    get "design/:token", to: "designs#show", as: :design # tablette simulée du Studio (V2-17/18), seule page encadrable
    post "hosts", to: "hosts#index" # nom d'employé cherché dans le corps, jamais dans l'adresse
    post "check_ins", to: "check_ins#create"
    post "presence_check", to: "check_ins#presence_check" # URG-01, REC-05 : passage déjà ouvert, dès l'identité
    # V2-3 : plus aucune recherche de visiteur par nom (/kiosk/expected et /kiosk/present retirées) ; e-mail exact validé
    # par un bouton, dans le corps (jamais dans l'adresse) ; V2-2 : « Je suis déjà venu·e ».
    post "arrivals/by_email", to: "identifications#arrival"
    post "departures/by_email", to: "identifications#departure"
    post "returning", to: "identifications#returning"
    post "identification/confirm", to: "identifications#confirm" # « Est-ce bien vous ? » (décision de 22h00, (2))
    post "arrivals/lookup", to: "arrivals#lookup"
    post "arrivals", to: "arrivals#create"
    post "policies", to: "policies#pending"
    post "tasks", to: "tasks#pending"
    post "safety", to: "safety#show"
    get "safety/video", to: "safety#video", as: :safety_video
    post "departures", to: "departures#create"
    get "label", to: "labels#show"
    get "wifi", to: "wifi#show"
    post "heartbeat", to: "home#heartbeat"
    post "remote", to: "remotes#create" # KIO-14 : QR « continuer sur mon téléphone »
    get "/", to: "home#show", as: :root
  end

  # API publique documentée (OpenAPI 3), jetons par entité.
  namespace :api do
    namespace :v1 do
      get "ping", to: "pings#show"
      resources :sites, only: %i[index show]
      resources :announcements, only: :index
    end
  end
  # Moteurs de l'édition Cloud (ADR-0020) : montés seulement s'ils se sont enregistrés ; aucun dans l'édition Community.
  Seuil::Extensions.mounts.each { |engine, at| mount engine => at }
  mount Rswag::Api::Engine => "/api-docs"
  mount Rswag::Ui::Engine => "/api/docs"

  # Enregistrement sans contact (KIO-14) : le téléphone du visiteur ouvre le parcours du kiosque qui a affiché le QR.
  get "/visit/kiosk", to: "kiosk_app/remotes#show", as: :guest_kiosk_remote # KIO-14 : jeton en ?token= (filtré des journaux, C12)

  # Pages publiques du visiteur par lien signé.
  scope "/visit", module: :guest, as: :guest do
    # Pass visiteur Apple / Google Wallet (OPT-03), lien signé de l'invitation.
    get "wallet/:token/apple", to: "wallets#apple", as: :wallet_apple
    get "wallet/:token/google", to: "wallets#google", as: :wallet_google
    get "wallet/:token/preview", to: "wallets#preview", as: :wallet_preview # OPT-03 simulé, démonstration seulement
    # RGPD-03 : texte de confidentialité d'une entité, page publique sans jeton ni donnée personnelle (identifiant public
    # UUID de l'entité) ; citée par l'invitation du visiteur pré-annoncé (guest_privacy_url(tenant, locale:)).
    get "privacy/:id", to: "privacy#show", as: :privacy
    get ":token", to: "links#show", as: :link
    post ":token/signatures", to: "signatures#create", as: :link_signatures
    post ":token/tasks", to: "tasks#create", as: :link_tasks
    post ":token/cancellation", to: "cancellations#create", as: :link_cancellation
    post ":token/questionnaire", to: "questionnaires#create", as: :link_questionnaire
    post ":token/sms", to: "sms_consents#create", as: :link_sms # NOT-07
    post ":token/locale", to: "locales#create", as: :link_locale # ADM-13 : langue du visiteur
  end

  root to: redirect("/app")
end
