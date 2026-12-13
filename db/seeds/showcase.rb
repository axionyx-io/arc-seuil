# frozen_string_literal: true

require "yaml"
require_relative "demo"
require_relative "showcase_ldif"

module Seuil
  module Seeds
    # Jeu de présentation commerciale (instance de démonstration publique) : deux sociétés FICTIVES, « Votre entreprise »
    # et « Entité partenaire » (noms neutres de mise en service), qui partagent un hall ; des personnes et des entreprises inventées, des adresses en
    # `.example` (RFC 2606), jamais un nom réel, une marque ou un client. Idempotent : chaque passage complète
    # l'historique jusqu'à la veille (visites passées, arrivées, départs) et pose les visites du jour s'il n'y en a
    # encore aucune, puis recalcule les statistiques. Aucun e-mail ni job mis en file. Jamais en test ni sur une
    # installation réelle : lancé seulement par `bin/rails seuil:showcase`.
    class Showcase < Demo
      DIRECTORY = Rails.root.join("db/seeds/showcase_directory.yml")
      HISTORY_DAYS = 90
      ZONE = "Europe/Zurich"
      RESCUE_LOGIN = "demo.secours"
      # Compte local de secours de démonstration, verrouillable (SECU-08) : mot de passe aléatoire jamais affiché ; dix
      # essais faux le verrouillent, l'administrateur le débloque depuis « Rôles ». Jamais celui d'Axionyx (RESCUE_LOGIN).
      LOCKABLE_LOGIN = "demo.verrou"
      # Nom distinct de celui du compte d'Axionyx (demo.secours, « Compte de secours (démonstration) ») : deux lignes au même
      # nom à l'écran « Rôles » prêtaient à confusion (rapport de la démo du 16/11).
      LOCKABLE_NAME = "Compte à verrouiller (démonstration)"
      LOCKABLE_MAILBOX = "secours.demo"
      # Visiteuse présente aujourd'hui au siège (liste d'urgence, URG-01, URG-05). V2-10 (Axionyx 02/12, décision Q8) : plus de
      # nom en écriture arabe dans le jeu (« ça ne sert à rien … c'était juste pour le site de démo ») ; nom accentué. La
      # prise en charge de l'écriture de droite à gauche reste prouvée sur des données de test (roster_pdf_rtl_spec).
      EMERGENCY_VISITOR = { first_name: "Maëlle", last_name: "Rochat-Brügger", email: "maelle.rochat-brugger@visiteurs.example", company: "Atelier Lumen Sàrl" }.freeze
      # Part des visites d'historique sans rendez-vous (visiteur venu sans pré-annonce, enregistré à la borne ou à
      # l'accueil) et part des arrivées à l'accueil où le visiteur signe le règlement (à la borne : toujours) : taux de
      # pré-annonce et de signature crédibles (STA-02, revue du 12/11, T13).
      WALK_IN_PERCENT = 20
      # Départ automatique du soir au siège (REC-08) et deux visiteurs d'hier soir partis ainsi : le marqueur et le
      # bandeau du registre se montrent dès le matin.
      AUTO_CHECKOUT_AT = "19:00"
      # Réseau des invités du jeu : nom neutre ; le robot de paramétrage pose celui du client.
      WIFI_SSID = "Wi-Fi Invités"
      # Passage horaire (xx:05) et sa marge : un créneau qui doit partir part au plus tard au passage qui précède l'alerte
      # de dépassement (REC-09), jamais après (trois alertes dans la boîte de démonstration).
      PASS_INTERVAL = 65.minutes
      # Prestataire soumis à approbation (VIS-16) : « Intervenant » ne l'est plus, l'approbation se
      # montre sur ce type dédié.
      SENSITIVE_TYPE = { key: "sensitive_contractor",
                         name: { "fr" => "Prestataire avec accès sensible", "de" => "Dienstleister mit Zugang zu sensiblen Bereichen",
                                 "en" => "Contractor with sensitive access" } }.freeze
      AUTO_DEPARTURES_YESTERDAY = 2
      DESK_SIGNED_PERCENT = 60

      FIRST_NAMES = %w[Aline Bastien Céline Damien Élodie Fabien Gaëlle Hervé Inès Joël Karine Loïc Mélanie Nathan Océane
                       Pascal Quentin Rachel Sylvain Tiphaine Ulrich Valérie Wendy Xavier Yasmine Zoé Anouk Benoît Clara Dorian].freeze
      LAST_NAMES = %w[Aubert Barras Chappuis Delacrétaz Esseiva Fivaz Gindrat Huguenin Iseli Jaquier Kohler Lambelet Monnier
                      Nicolet Oberson Pittet Quartier Reymond Stähli Tissot Uldry Vuilleumier Wyss Yerly Zbinden].freeze
      # Entreprises inventées (aucune enseigne existante visée) ; « (fictive) » n'est pas affiché pour garder l'écran réel.
      COMPANIES = [ "Atelier Lumen Sàrl", "Bureau Orion Conseil", "Cimes Ingénierie SA", "Delta Maintenance Sàrl",
                    "Équinoxe Logistique SA", "Fjord Systems GmbH", "Grand-Pré Électricité Sàrl", "Helix Analyses SA",
                    "Iris Nettoyage Sàrl", "Jura Mécatronique SA", "Kappa Formation", "Lac-Bleu Transports SA" ].freeze
      PURPOSES = [ "Réunion de projet", "Audit qualité", "Maintenance de la ligne 2", "Entretien d'embauche",
                   "Livraison de matériel", "Visite de l'atelier", "Formation sécurité", "Revue de contrat" ].freeze
      # Types tirés au sort par jour ; le poids reflète un site de production (visiteurs, intervenants, livreurs…).
      TYPE_WEIGHTS = { "visitor" => 5, "contractor" => 3, "delivery" => 2, "candidate" => 1, "group" => 1 }.freeze
      # Journée type : [heure, type, état visé]. Un créneau passe à l'état visé seulement quand son heure est passée
      # (`seuil:showcase` relancé chaque heure fait avancer la journée) ; un créneau « expected » n'est jamais touché.
      TODAY = [ [ "07:00", "contractor", :present ], [ "07:15", "delivery", :left ], [ "07:30", "visitor", :present ],
                [ "08:30", "contractor", :left ], [ "09:00", "visitor", :present ], [ "09:30", "delivery", :left ],
                [ "10:00", "visitor", :present ], [ "10:30", "contractor", :present ], [ "11:00", "candidate", :expected ],
                [ "13:30", "visitor", :present ], [ "14:00", "group", :expected ], [ "15:00", "contractor", :expected ],
                [ "16:00", "visitor", :expected ] ].freeze

      # Double authentification de démonstration (SECU-03, 2FA tous comptes, ajout Axionyx 27/11) : secret TOTP FIXE en base32,
      # lu dans l'environnement seulement (jamais dans le code), commun aux comptes de démonstration de l'annuaire.
      TOTP_SECRET_ENV = "SEUIL_DEMO_TOTP_SECRET"

      # install: true = installation complète même sur une base déjà installée (specs du chemin de remise à neuf ; en vrai,
      # demo.sh reset repart d'une base vide, donc toujours installée en entier).
      def run(install: false)
        totp_secret = demo_totp_secret
        roles = Seuil::Permissions.install_built_in_roles!.index_by(&:key)
        demo = tenant!("demo", Seuil::Demo::FICTITIOUS.fetch("demo"), colors: { "primary" => "#0b5a73", "accent" => "#e8a33d" })
        partner = tenant!("demo-partenaire", Seuil::Demo::FICTITIOUS.fetch("demo-partenaire"), colors: { "primary" => "#5b3f8c", "accent" => "#3fb39b" })
        tenants = { "demo" => demo, "demo-partenaire" => partner }
        # Décision d'Axionyx du 28/11 : après le 1er passage (installation : le siège existe), le passage horaire ne repose
        # plus AUCUN réglage ni aucune donnée de configuration : il crée seulement ce qui manque à la journée fictive.
        return hourly!(demo, partner) if installed? && !install

        # Noms neutres : l'administrateur les remplace à l'écran par ceux du client présenté.
        hq = site!("Siège", "Rue de l'Exemple 10, 2000 Neuchâtel", [ [ demo, true ] ], key: "hq")
        plant = site!("Atelier", "Chemin des Essais 4, 2300 La Chaux-de-Fonds", [ [ demo, true ] ], key: "plant")
        hall = site!("Hall partagé", "Place de l'Exemple 1, 1003 Lausanne", [ [ demo, false ], [ partner, true ] ], key: "hall")
        [ [ hq, "Tablette accueil siège" ], [ plant, "Tablette accueil atelier" ], [ hall, "Tablette hall partagé" ] ].each { |s, n| kiosk!(s, n) }
        assembly_points!(hq => [ %w[parking-nord Parking\ nord Parkplatz\ Nord North\ car\ park], %w[cour Cour\ intérieure Innenhof Inner\ courtyard] ],
                         plant => [ %w[portail Portail\ principal Haupttor Main\ gate] ],
                         hall => [ %w[parvis Parvis\ de\ la\ gare Bahnhofvorplatz Station\ forecourt] ])

        directory = YAML.safe_load_file(DIRECTORY)
        groups = directory.fetch("groups").index_by { |g| g["dn"] }
        groups.each_value do |group|
          ActsAsTenant.with_tenant(tenants.fetch(group["tenant"])) do
            GroupRoleMapping.find_or_create_by!(group_dn: group["dn"], role: roles.fetch(group["role"]))
          end
        end
        tenants.each_value do |tenant|
          ActsAsTenant.with_tenant(tenant) do
            types = VisitorType.install_defaults!
            # Point 2 de la fiche V2 : la démonstration montre la fonction (masquée par défaut pour toute autre entité) et,
            # pour le type « Visiteur », le téléphone (facultatif) : la fiche du « déjà venu » le montre masqué (« •••• 53 »).
            # Le défaut d'une entité neuve ne change pas : téléphone masqué partout.
            FormField.where(key: "job_title", requirement: "hidden").update_all(requirement: "optional", updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
            types.find { |type| type.key == "visitor" }&.form_fields&.where(key: "phone", requirement: "hidden")
                 &.update_all(requirement: "optional", updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
          end
        end
        directory.fetch("users").each do |attrs|
          user = user!(attrs)
          attrs.fetch("groups", []).each do |dn|
            group = groups.fetch(dn)
            assign!(tenants.fetch(group["tenant"]), user, roles.fetch(group["role"]), dn)
          end
        end
        directory.fetch("users").select { |attrs| attrs["manager"] }.each do |attrs|
          User.find_by!(login: attrs["login"]).update!(manager: User.find_by!(login: attrs["manager"]))
        end
        rescue_admin!(demo, roles.fetch("admin"))
        # Relecture d'Axionyx du 28/11 : à la remise à neuf, l'annuaire relié (LDAP de l'instance) fait foi AVANT tout envoi ;
        # sinon le premier e-mail (« connexion unique modifiée ») partait à l'adresse du jeu, pas à celle de l'annuaire.
        sync_directory_first!
        # Comptes enrôlés : ceux du jeu, et tout compte de l'annuaire qui porte un rôle dans une entité fictive (comptes
        # d'audit, point 14 du chantier du 27/11), après la synchronisation qui les crée.
        demo_two_factor!(tenants.values, directory.fetch("users").pluck("login") + directory_role_holders(tenants.values), totp_secret) if totp_secret

        settings!(demo, hq, default: true, equipped: true)
        settings!(demo, plant)
        settings!(demo, hall)
        settings!(partner, hall, default: true, equipped: true)
        simulated_wifi_controller!(partner)
        demo_sso!(demo, roles)
        hosts = directory.fetch("users").select { |u| u["host"] }.group_by { |u| groups.fetch(u["groups"].first)["tenant"] }
        # REC-08 : réglage visible et actif ; au hall aussi, pour que ses présents du jour partent à l'heure.
        [ hq, hall ].each { |site| site.update!(auto_checkout_at: AUTO_CHECKOUT_AT) if site.auto_checkout_at.nil? }
        ActsAsTenant.with_tenant(demo) do
          history!([ hq, plant ], logins(hosts, "demo"))
          auto_departures_yesterday!(hq, logins(hosts, "demo"))
          today!(hq, logins(hosts, "demo"))
          watchlist!
          emergency_visitor_today!(hq, User.find_by!(login: "demo.hote"))
          assistant!(User.find_by!(login: "demo.hote"), User.find_by!(login: "demo.accueil"))
          parcel_with_photo!(hq, User.find_by!(login: "demo.hote"), User.find_by!(login: "demo.accueil"))
          visit_to_approve!(hq, User.find_by!(login: "demo.hote"))
          lockable_rescue!(roles.fetch("reception"))
          scheduled_export_ready!(User.find_by!(login: "demo.admin"))
          Statistics.catch_up!
        end
        ActsAsTenant.with_tenant(partner) do
          history!([ hall ], logins(hosts, "demo-partenaire"), per_day: 2..4)
          today!(hall, logins(hosts, "demo-partenaire"), slots: TODAY.first(4))
          Statistics.catch_up!
        end
        shared_watchlist!(hall, demo, partner)

        puts "Démo : #{Tenant.count} entités, #{Site.count} sites, #{Kiosk.count} kiosques, #{User.count} utilisateurs"
      end

      # Recalage du jeu gelé (DemoDateShift) : l'historique décalé de 7·⌊N/7⌋ jours garde ses jours de la
      # semaine ; les jours ouvrés restés vides jusqu'à hier sont complétés ici (un jour qui a des visites n'est jamais
      # touché), avec les départs automatiques d'hier et les statistiques. Jamais la journée du jour, jamais un e-mail.
      def fill_history!
        directory = YAML.safe_load_file(DIRECTORY)
        groups = directory.fetch("groups").index_by { |g| g["dn"] }
        hosts = directory.fetch("users").select { |u| u["host"] }.group_by { |u| groups.fetch(u["groups"].first)["tenant"] }
        hq, plant, hall = sites = %w[hq plant hall].map { |key| Site.find_by(public_id: self.class.stable_site_id(key)) }
        return if sites.any?(&:nil?) # pas le jeu de présentation : rien à compléter

        ActsAsTenant.with_tenant(Tenant.find_by!(slug: "demo")) do
          history!([ hq, plant ], logins(hosts, "demo"))
          auto_departures_yesterday!(hq, logins(hosts, "demo"))
          Statistics.catch_up!
        end
        ActsAsTenant.with_tenant(Tenant.find_by!(slug: "demo-partenaire")) do
          history!([ hall ], logins(hosts, "demo-partenaire"), per_day: 2..4)
          Statistics.catch_up!
        end
      end

      private

      # Le siège (identifiant stable) n'existe qu'après une installation : une base remise à neuf n'en a pas.
      def installed? = Site.exists?(public_id: self.class.stable_site_id("hq"))

      # Passage horaire après l'installation : historique des jours manquants, créneaux du jour (ses propres visites, si
      # personne n'y a touché), phrase Wi-Fi du jour là où le Wi-Fi est activé, statistiques. Rien d'autre : ni site, ni
      # type, ni réglage, ni compte, ni rôle.
      def hourly!(demo, partner)
        hq = Site.find_by(public_id: self.class.stable_site_id("hq"))
        plant = Site.find_by(public_id: self.class.stable_site_id("plant"))
        hall = Site.find_by(public_id: self.class.stable_site_id("hall"))
        directory = YAML.safe_load_file(DIRECTORY)
        groups = directory.fetch("groups").index_by { |g| g["dn"] }
        hosts = directory.fetch("users").select { |u| u["host"] }.group_by { |u| groups.fetch(u["groups"].first)["tenant"] }
        ActsAsTenant.with_tenant(demo) do
          history!([ hq, plant ].compact, logins(hosts, "demo"))
          if hq
            today!(hq, logins(hosts, "demo"))
            daily_passphrase!(hq.site_tenant_for(demo))
          end
          Statistics.catch_up!
        end
        ActsAsTenant.with_tenant(partner) do
          if hall
            history!([ hall ], logins(hosts, "demo-partenaire"), per_day: 2..4)
            today!(hall, logins(hosts, "demo-partenaire"), slots: TODAY.first(4))
            daily_passphrase!(hall.site_tenant_for(partner))
          end
          Statistics.catch_up!
        end
        puts "Démo : #{Tenant.count} entités, #{Site.count} sites, #{Kiosk.count} kiosques, #{User.count} utilisateurs (passage horaire)"
      end

      # Phrase Wi-Fi du jour (comme l'administrateur chaque matin), seulement si le Wi-Fi est activé et qu'il n'y en a pas
      # encore pour aujourd'hui ; le nom du réseau n'est jamais reposé.
      def daily_passphrase!(site_tenant)
        return unless site_tenant&.site_settings&.wifi_enabled
        return if Seuil::Adapters::Wifi::DailyPassphrase.new(site_tenant: site_tenant).current?

        site_tenant.generate_wifi_passphrase!
        site_tenant.activate_wifi_passphrase!
      end

      # Export programmé prêt (STA-06, simulation démo du 27/11) : « Envoyer maintenant (démonstration) » est exerçable
      # dès la remise à neuf, sans attendre lundi.
      def scheduled_export_ready!(admin)
        ScheduledExport.find_or_create_by!(user: admin, frequency: "weekly", site: nil)
      end

      # Points de rassemblement (URG-03) : sans eux, l'appel d'une évacuation ne peut pas être montré. Posés seulement si
      # le site n'en a aucun : une modification faite pendant une démonstration n'est pas écrasée par le passage horaire.
      def assembly_points!(points_by_site)
        points_by_site.each do |site, points|
          next if site.assembly_point_list.any?

          site.update!(assembly_points: points.map { |key, fr, de, en| { "key" => key, "name_i18n" => { "fr" => fr, "de" => de, "en" => en } } })
        end
      end

      # Entité créée au premier passage ; ses couleurs, langues et texte de confidentialité changés pendant une
      # démonstration ne sont plus réécrits ensuite (ADM-06, audit neutre du 26/11). Identifiant public STABLE (INT-09,
      # décision d'Axionyx du 27/11) : la preuve DNS du domaine de connexion unique en dépend, et chaque remise à neuf
      # recrée la base.
      def tenant!(slug, name, colors:)
        Tenant.find_by(slug: slug) || begin
          Tenant.create!(slug: slug, name: name, public_id: self.class.stable_public_id(slug))
          super
        end
      end

      # UUID au format v7 dérivé du slug (entités FICTIVES de la démo seulement ; jamais une entité réelle).
      # Refonte visuelle 27/11, point 23 : la démonstration se paramètre PAR L'INTERFACE (nom de l'entité, sites, adresses,
      # fuseau, kiosques), comme chez un client ; le passage horaire ne défait rien. Un site est reconnu à son identifiant
      # public stable (jamais à son nom, qui se change à l'écran) ; un site d'une démo déjà en place est repris une fois
      # par son nom d'origine. Nom, adresse et fuseau ne sont posés qu'à la création.
      def site!(name, address, tenants, key:)
        site = Site.find_by(public_id: self.class.stable_site_id(key)) || adopt_site(name, key) ||
               Site.create!(name: name, address: address, time_zone: ZONE, public_id: self.class.stable_site_id(key))
        tenants.each { |tenant, primary| site.site_tenants.find_or_initialize_by(tenant: tenant).update!(primary: primary) }
        site
      end

      def adopt_site(name, key)
        site = Site.find_by(name: name)
        return unless site

        Site.where(id: site.id).update_all(public_id: self.class.stable_site_id(key)) # rubocop:disable Rails/SkipsModelValidations
        site.reload
      end

      # Un kiosque renommé à l'écran n'est jamais recréé : le site garde ceux qu'il a.
      def kiosk!(site, name)
        site.kiosks.first || site.kiosks.create!(name: name)
      end

      # Nom, adresse, service et téléphone d'une personne : posés à la création seulement ; ensuite l'annuaire (LDAP de
      # l'instance) fait foi, comme chez un client. L'état actif et la source suivent toujours le jeu.
      def user!(attrs)
        user = User.find_by(login: attrs["login"])
        return super unless user

        user.update!(ad_guid: user.ad_guid.presence || attrs["guid"], active: !attrs["disabled"], source: "ldap")
        user
      end

      def self.stable_site_id(key) = stable_public_id("site:#{key}")

      def self.stable_public_id(slug)
        h = Digest::SHA256.hexdigest("arc-seuil:demo-tenant:#{slug}")
        "#{h[0, 8]}-#{h[8, 4]}-7#{h[13, 3]}-#{((h[16].to_i(16) & 0x3) | 0x8).to_s(16)}#{h[17, 3]}-#{h[20, 12]}"
      end

      # INT-09 : connexion unique de démonstration par un fournisseur d'identité OIDC de démonstration (Keycloak par
      # exemple), seulement si l'instance le déclare : secret du client, émetteur ET domaine en variables d'environnement
      # (SEUIL_DEMO_SSO_*, .env.example), jamais en dur. Le domaine n'est jamais posé vérifié sans sa preuve DNS (TXT) ;
      # groupe des hôtes → rôle hôte. La connexion par l'annuaire reste ouverte.
      SSO_DEFAULT_GROUP = "oidc:seuil-demo-hotes"
      SSO_DEFAULT_CLIENT_ID = "seuil-demo"

      # Annuaire injoignable (la passe s'arrête et le journalise) ou panne imprévue : journalisé, et le jeu continue avec ses
      # propres comptes ; jamais une démo vide (condition d'Axionyx du 28/11 04h37).
      def sync_directory_first!
        sync = directory_for_sync
        CrossTenant::DirectorySync.run(directory: sync, actor: "showcase") if sync
      rescue StandardError => e
        Rails.logger.warn({ event: "showcase.directory_sync_failed", error: e.class.name }.to_json)
        Seuil::Audit.record("directory.sync_aborted", actor: "showcase", tenant: nil, after: { "reason" => "error", "trigger" => "showcase" })
      end

      # Annuaire réellement relié (LDAP) seulement : un annuaire factice ou absent ne remplace jamais les comptes du jeu.
      def directory_for_sync
        directory = Seuil::Adapters.for(:directory)
        directory if directory.is_a?(Seuil::Adapters::Directory::Ldap)
      end

      def demo_sso!(tenant, roles)
        secret = ENV["SEUIL_DEMO_SSO_CLIENT_SECRET"].presence
        issuer = ENV["SEUIL_DEMO_SSO_ISSUER"].presence
        sso_domain = ENV["SEUIL_DEMO_SSO_DOMAIN"].presence
        return unless secret && issuer && sso_domain

        client_id = ENV["SEUIL_DEMO_SSO_CLIENT_ID"].presence || SSO_DEFAULT_CLIENT_ID
        group = ENV["SEUIL_DEMO_SSO_GROUP"].presence || SSO_DEFAULT_GROUP

        ActsAsTenant.with_tenant(tenant) do
          provider = SsoProvider.find_or_initialize_by(tenant: tenant)
          if provider.new_record?
            provider.update!(protocol: "oidc", issuer: issuer, client_id: client_id, client_secret: secret, groups_claim: "groups", enabled: true)
          end
          domain = provider.domains.find_or_create_by!(domain: sso_domain) { |d| d.tenant = tenant }
          domain.verify!(by: "dns", actor: "showcase") if !domain.verified? && domain.dns_proof?
          GroupRoleMapping.find_or_create_by!(group_dn: group, role: roles.fetch("host"))
        end
      end

      # INT-04 (audit neutre du 26/11) : l'entité partenaire montre un accès Wi-Fi limité à la visite, par le contrôleur
      # SIMULÉ (affiché « Simulation ») ; l'entité présentée garde la phrase du jour. Posé une fois : un choix fait pendant une
      # démonstration n'est pas rétabli au passage horaire.
      def simulated_wifi_controller!(tenant)
        return if tenant.settings.to_h.key?("adapters")

        tenant.update!(settings: tenant.settings.to_h.merge("adapters" => { "wifi" => "fake" }))
      end

      def demo_totp_secret
        secret = ENV.fetch(TOTP_SECRET_ENV, "").strip.upcase.delete(" ")
        return nil if secret.empty?
        raise ArgumentError, "#{TOTP_SECRET_ENV} : base32 attendu (A-Z, 2-7), 16 caractères au moins" unless secret.match?(/\A[A-Z2-7]{16,}=*\z/)

        secret
      end

      # Comptes de démonstration enrôlés avec le secret de l'environnement ; un enrôlement déjà présent n'est jamais réécrit.
      # Le réglage des entités fictives n'est activé qu'au passage qui enrôle (premier passage avec la variable) : coupé
      # pendant une démonstration, il n'est pas rétabli par le passage horaire.
      def demo_two_factor!(tenants, logins, secret)
        enrolled = User.where(login: logins, source: "ldap").reject(&:otp_enabled?).each { |user| Authentication::Totp.enroll!(user, secret) }
        return if enrolled.empty?

        tenants.each { |tenant| tenant.update!(two_factor_required: true) unless tenant.two_factor_required }
      end

      def directory_role_holders(tenants)
        User.where(source: "ldap", id: ActsAsTenant.without_tenant { RoleAssignment.where(tenant: tenants).select(:user_id) }).pluck(:login)
      end

      def logins(hosts, slug) = hosts.fetch(slug).map { |u| User.find_by!(login: u["login"]) }

      # Compte local de secours de l'instance (2FA, créé une fois par `seuil:rescue_account`) : gardé par la remise à neuf,
      # il retrouve ici son rôle d'administrateur de l'entité présentée.
      def rescue_admin!(tenant, role)
        user = User.find_by(login: RESCUE_LOGIN, source: "local")
        return unless user

        ActsAsTenant.with_tenant(tenant) { RoleAssignment.find_or_initialize_by(user: user, role: role).update!(source: "manual") }
      end

      # `equipped` : site d'accueil équipé, Wi-Fi invité (phrase du jour générée et activée chaque jour, comme le ferait
      # l'administrateur) et badges temporaires (KIO-06, REC-05, NOT-03), pour que la borne les montre.
      # Posé au premier passage seulement (réglages encore vides) : un texte de la borne, le Wi-Fi ou les badges changés
      # pendant une démonstration ne sont plus rétablis par le passage horaire (audit neutre du 26/11, ADM-06 : textes
      # d'accueil et de fin revenus à leur valeur d'origine à 16h05, 17h05 et 18h05).
      def settings!(tenant, site, default: false, equipped: false)
        ActsAsTenant.with_tenant(tenant) do
          texts = SITE_TEXTS
          if default
            texts = texts.merge("welcome" => { "fr" => "Bienvenue chez #{tenant.name}", "de" => "Willkommen bei #{tenant.name}",
                                               "en" => "Welcome to #{tenant.name}" })
          end
          site_tenant = site.site_tenant_for(tenant)
          if site_tenant.settings.blank? || !site_tenant.settings.key?("texts")
            site_tenant.update_settings!(default_site: default, texts: texts, **(equipped ? { wifi_enabled: true, access_control: true } : {}))
          end
          daily_wifi!(site_tenant) if equipped && site_tenant.site_settings.wifi_enabled
          next if Policy.current_for("safety")

          Policy.create!(kind: "safety", version: Policy.next_version("safety"), active: true, validity_days: 365,
                         title_i18n: { "fr" => "Consignes de sécurité", "de" => "Sicherheitshinweise", "en" => "Safety instructions" },
                         body_i18n: SAFETY_BODY)
        end
      end

      def daily_wifi!(site_tenant)
        site_tenant.update!(wifi_ssid: WIFI_SSID) if site_tenant.wifi_ssid.blank?
        return if Seuil::Adapters::Wifi::DailyPassphrase.new(site_tenant: site_tenant).current?

        site_tenant.generate_wifi_passphrase!
        site_tenant.activate_wifi_passphrase!
      end

      # Générateur déterministe par jour : relancer le même jour ne change rien, le jour suivant complète la veille.
      def rng(day, salt) = Random.new(Digest::SHA256.hexdigest("#{ActsAsTenant.current_tenant.slug}-#{salt}-#{day}").to_i(16) % (2**62))

      def history!(sites, hosts, per_day: 6..14)
        zone = ActiveSupport::TimeZone[ZONE]
        today = zone.today
        types = VisitorType.all.index_by(&:key)
        pool = TYPE_WEIGHTS.flat_map { |key, weight| [ key ] * weight }
        ((today - HISTORY_DAYS)...today).each do |day|
          next if day.saturday? || day.sunday?
          next if Visit.where(site: sites, scheduled_at: zone.local(day.year, day.month, day.day).all_day).exists?

          random = rng(day, "history")
          random.rand(per_day).times do
            site = sites.sample(random: random)
            at = zone.local(day.year, day.month, day.day, random.rand(8..16), [ 0, 15, 30, 45 ].sample(random: random))
            outcome = random.rand(100)
            status = if outcome < 6 then "cancelled" elsif outcome < 11 then "no_show" else "left" end
            walk_in = status == "left" && random.rand(100) < WALK_IN_PERCENT
            visit!(site: site, host: hosts.sample(random: random), type: types.fetch(pool.sample(random: random)), at: at,
                   status: status, random: random, origin: random.rand(100) < 70 ? "kiosk" : "desk", announced: !walk_in)
          end
        end
      end

      def today!(site, hosts, slots: TODAY)
        zone = ActiveSupport::TimeZone[ZONE]
        today = zone.today
        types = VisitorType.all.index_by(&:key)
        slots.each_with_index do |(time, type, target), index|
          hour, minute = time.split(":").map(&:to_i)
          at = zone.local(today.year, today.month, today.day, hour, minute)
          random = rng(today, "today-#{index}")
          # Décision d'Axionyx du 28/11 : le créneau est reconnu à son identifiant STABLE (jamais à l'heure : une visite qu'un
          # utilisateur crée à l'heure d'un créneau n'est jamais adoptée) ; il n'avance que si personne n'y a touché.
          slot_id = self.class.stable_public_id("visit:#{site.public_id}:#{at.iso8601}")
          # Un présent du jour a sa fin prévue à l'heure du départ automatique : jamais d'alerte de dépassement le jour
          # même.
          visit = Visit.find_by(public_id: slot_id) ||
                  visit!(site: site, host: hosts[index % hosts.size], type: types.fetch(type), at: at, status: "expected", random: random,
                         public_id: slot_id, duration_min: target == :present ? minutes_until_close(at) : nil)
          advance!(visit, target, random) if at <= Time.current && !touched_by_user?(visit)
        end
      end

      # Une visite de démonstration à laquelle un utilisateur a touché (modifiée, annulée, arrivée ou départ enregistrés à
      # l'écran) porte au moins un événement de journal, sur elle ou sur un de ses passages ; le jeu, lui, n'en écrit aucun.
      def touched_by_user?(visit)
        AuditEvent.where(subject: visit).exists? ||
          AuditEvent.where(subject_type: "CheckIn", subject_id: visit.check_ins.select(:id)).exists?
      end

      # Fait avancer un créneau du jour : arrivée à l'heure prévue, puis départ une fois la durée écoulée. Une visite
      # déjà traitée à la main (arrivée, départ ou annulation par la personne qui présente) n'est plus modifiée.
      def advance!(visit, target, random)
        return if target == :expected

        if visit.status == "expected"
          arrived = [ visit.scheduled_at + random.rand(-5..10).minutes, Time.current ].min
          visit.visit_visitors.includes(:visitor).find_each do |link|
            check_in = CheckIn.create!(visit: visit, visitor: link.visitor, site: visit.site, arrived_at: arrived, origin: "kiosk",
                                       kiosk: visit.site.kiosks.first)
            sign!(check_in, random)
            link.update!(status: "arrived")
          end
          visit.update!(status: "arrived")
        end
        return unless target == :left && visit.status == "arrived"

        # Départ à la fin prévue, ou dès ce passage si l'alerte de dépassement (fin prévue plus la marge du site) tomberait
        # avant le passage suivant : le visiteur part alors un peu plus tôt, jamais dans le futur.
        open = visit.check_ins.where(left_at: nil).to_a
        ends = open.map { |check_in| OverstayAlert.expected_end(check_in) }.max || (visit.scheduled_at + visit.duration_min.minutes)
        return if ends + overstay_margin(visit).minutes > Time.current + PASS_INTERVAL

        open.each do |check_in|
          left = [ OverstayAlert.expected_end(check_in), Time.current ].min
          return if left <= check_in.arrived_at # arrivé à ce passage même : le suivant le fera partir

          check_in.update!(left_at: left)
        end
        visit.visit_visitors.update_all(status: "left") # rubocop:disable Rails/SkipsModelValidations
        visit.update!(status: "left")
      end

      def overstay_margin(visit) = visit.site.site_tenant_for(ActsAsTenant.current_tenant)&.site_settings&.overstay_margin_min || 30

      # Minutes de `at` jusqu'à l'heure du départ automatique du même jour.
      # Remise à neuf du soir (chaîne du soir, après le départ automatique) : jamais une durée nulle ou négative (refus de
      # Visit, seuil:showcase interrompu) ; la présence court alors jusqu'à la fin de la journée.
      def minutes_until_close(at)
        hour, minute = AUTO_CHECKOUT_AT.split(":").map(&:to_i)
        close = at.change(hour: hour, min: minute)
        close = at.end_of_day if close <= at
        [ ((close - at) / 60).round, 1 ].max
      end

      def visit!(site:, host:, type:, at:, status:, random:, origin: "kiosk", announced: true, public_id: nil, duration_min: nil)
        participants = type.group_visit ? random.rand(3..6) : 1
        duration = [ 30, 60, 90, 120 ].sample(random: random) # tiré même si la durée est imposée : suite du tirage inchangée
        visit = Visit.create!(public_id: public_id, site: site, host_user: host, created_by: announced ? host : nil, visitor_type: type, scheduled_at: at,
                              duration_min: duration_min || duration, purpose: PURPOSES.sample(random: random),
                              status: status, participants_count: participants, cancelled_at: status == "cancelled" ? at - 1.day : nil)
        Array.new(participants).each do
          visitor = visitor!(random)
          # Créneau du jour (public_id stable) : jamais la même personne à deux visites du jour sur ce site (passe 23h55 du
          # 02/12, nuit du 05/01/2027 : deuxième arrivée refusée par l'index des passages ouverts). Nouveau tirage seulement
          # en cas de doublon : les autres jours gardent exactement le même jeu.
          20.times { public_id && visited_today?(visitor, site, at) ? visitor = visitor!(random) : break }
          next if visit.visit_visitors.exists?(visitor: visitor) # même personne tirée deux fois dans un groupe

          VisitVisitor.create!(visit: visit, visitor: visitor, status: status)
          next unless %w[arrived left].include?(status)

          arrived = at + random.rand(-10..15).minutes
          check_in = CheckIn.create!(visit: visit, visitor: visitor, site: site, arrived_at: arrived, origin: origin,
                                     left_at: status == "left" ? arrived + random.rand(25..150).minutes : nil,
                                     kiosk: origin == "kiosk" ? site.kiosks.first : nil)
          sign!(check_in, random)
        end
        visit
      end

      # Hier (même un samedi ou un dimanche : intervenant de week-end), deux visiteurs restés après l'heure réglée partent
      # automatiquement à cette heure, comme le ferait AutoCheckout ; une seule fois par jour.
      def auto_departures_yesterday!(site, hosts)
        zone = ActiveSupport::TimeZone[ZONE]
        day = zone.today - 1
        return if CheckIn.where(site: site, departure_origin: AutoCheckout::ORIGIN, left_at: day.in_time_zone(zone).all_day).exists?

        cutoff = AutoCheckout.cutoff_for(site, zone.local(day.year, day.month, day.day, 12, 0))
        random = rng(day, "auto-departures")
        types = VisitorType.all.index_by(&:key)
        AUTO_DEPARTURES_YESTERDAY.times do |index|
          at = zone.local(day.year, day.month, day.day, 16, 30 * index)
          visit = visit!(site: site, host: hosts.sample(random: random), type: types.fetch("contractor"), at: at, status: "arrived",
                         random: random)
          visit.check_ins.find_each { |check_in| ArrivalRecorder.depart!(check_in, origin: AutoCheckout::ORIGIN, at: cutoff) }
        end
      end

      # Signature du règlement à l'arrivée, comme la borne l'exige (KIO-05) : toujours à la borne, souvent à l'accueil
      # (sinon prise de connaissance sur papier). Une signature valable (un an) dispense le visiteur qui revient. Image
      # tracée et chiffrée comme une vraie, preuve figée (version, empreinte du texte signé).
      def sign!(check_in, random)
        type = check_in.visit.visitor_type
        policy = Policy.current_for("safety")
        # Étape « règlement » au parcours SERVI au site (V2-14 : jamais la colonne flow, décision 03/12 00h38).
        return unless policy && Journey::Published.for(type, site_tenant: check_in.site.site_tenant_for(check_in.tenant)).steps.include?("policy")
        return if check_in.origin == "desk" && random.rand(100) >= DESK_SIGNED_PERCENT

        at = check_in.arrived_at
        return if Signature.where(visitor: check_in.visitor, policy: policy).where(signed_at: ..at).where(expires_at: at..).exists?

        png = signature_png(random)
        signature = Signature.new(visitor: check_in.visitor, policy: policy, policy_version: policy.version, signed_at: at,
                                  expires_at: at + policy.validity_days.days, check_in: check_in, via: check_in.origin == "desk" ? "desk" : "kiosk",
                                  locale: "fr", policy_sha256: policy.content_sha256("fr"), image_sha256: Digest::SHA256.hexdigest(png))
        # Blob marqué analysé : aucun job d'analyse mis en file (une image de signature n'a rien à analyser).
        signature.image.attach(ActiveStorage::Blob.create_and_upload!(io: StringIO.new(png), filename: "signature.png", content_type: "image/png",
                                                                      metadata: { "identified" => true, "analyzed" => true }))
        signature.save!
      end

      # Trait de signature fictif (PNG RGBA, encre noire sur fond transparent), différent pour chaque passage.
      def signature_png(random, width: 300, height: 100)
        rows = Array.new(height) { Array.new(width * 4, 0) }
        amplitude = random.rand(15..32)
        frequency = random.rand(3..7) / 100.0
        phase = random.rand * Math::PI * 2
        (20...(width - 20)).each do |x|
          y = ((height / 2) + (amplitude * Math.sin((x * frequency) + phase))).round
          ((y - 1)..(y + 1)).each { |row| rows[row][(x * 4) + 3] = 255 if row.between?(0, height - 1) }
        end
        SignaturePng.encode(width, height, 6, rows)
      end

      # Carnet partagé : la même personne revient (habitués), comme sur un vrai site.
      def visited_today?(visitor, site, at)
        VisitVisitor.joins(:visit).where(visitor: visitor, visits: { site_id: site.id, scheduled_at: at.all_day }).exists?
      end

      def visitor!(random)
        first = FIRST_NAMES.sample(random: random)
        last = LAST_NAMES.sample(random: random)
        email = "#{I18n.transliterate(first)}.#{I18n.transliterate(last)}@visiteurs.example".downcase
        Visitor.match_in(Visitor.shared, "last_name" => last, "first_name" => first, "email" => email) ||
          Visitor.create!(first_name: first, last_name: last, email: email, company: COMPANIES.sample(random: random))
      end

      # Lot 4 : visiteuse présente aujourd'hui au siège (une arrivée par jour), pour la liste d'urgence.
      def emergency_visitor_today!(site, host)
        zone = ActiveSupport::TimeZone[ZONE]
        visitor = Visitor.match_in(Visitor.shared, EMERGENCY_VISITOR.slice(:last_name, :first_name, :email).stringify_keys) || Visitor.create!(**EMERGENCY_VISITOR)
        return if CheckIn.where(site: site, visitor: visitor, arrived_at: zone.today.in_time_zone(zone).all_day).exists?

        # Arrivée à 8 h au plus tôt, jamais dans le futur (audit neutre du 26/11 : « arrivée à 08:00 » vue à 06:43) : avant
        # 8 h, le passage horaire suivant la pose. Jeu valable à TOUTE heure (contrôle d'Axionyx du 28/11 au soir : posé
        # après 20 h, l'arrivée tombait à 19 h ou plus tard, durée 0 ou négative, visite refusée) : arrivée au plus tard une
        # heure avant le départ automatique ; posée après lui, la visiteuse est déjà partie à cette heure-là, comme l'aurait
        # fait le départ automatique (REC-08), sans événement de journal (le jeu n'en écrit aucun).
        close = zone.now.change(hour: AUTO_CHECKOUT_AT.split(":").first.to_i, min: AUTO_CHECKOUT_AT.split(":").last.to_i)
        at = [ [ zone.now.change(min: 0) - 1.hour, close - 1.hour ].min, zone.now.beginning_of_day + 8.hours ].max
        return if at > zone.now
        gone = zone.now >= close
        visit = Visit.create!(site: site, host_user: host, created_by: host, visitor_type: VisitorType.find_by!(key: "visitor"), scheduled_at: at,
                              # Décision d'assemblage : fin au départ automatique, sur site à toute heure de restauration (aucune
                              # alerte de dépassement le jour même ; recalage : F = max(18:00, 19:00) = 19:00).
                              duration_min: minutes_until_close(at.in_time_zone(zone)), purpose: PURPOSES.first, status: gone ? "left" : "arrived",
                              participants_count: 1)
        VisitVisitor.create!(visit: visit, visitor: visitor, status: gone ? "left" : "arrived")
        CheckIn.create!(visit: visit, visitor: visitor, site: site, arrived_at: at, origin: "desk",
                        left_at: (close if gone), left_recorded_at: (close if gone), departure_origin: (AutoCheckout::ORIGIN if gone))
      end

      # Lot 4 (OPT-01) : un colis en attente avec la photo de son étiquette (image inventée, sans texte ni métadonnée),
      # tant qu'aucun colis n'attend au siège. Enregistré PRÉVENU comme à l'écran (« Relances :
      # non prévenu » brouillait le colis du scénario) : avis par Notifier au destinataire et à son assistant (NOT-05),
      # le seul e-mail du jeu, à l'installation seulement (seuil:showcase ne tourne que sur une instance de présentation).
      def parcel_with_photo!(site, recipient, receptionist)
        return if Parcel.where(site: site, status: "awaiting").exists?

        parcel = Parcel.create!(site: site, recipient_user: recipient, carrier: "Coursier Express (fictif)", reference: "DEMO-0001",
                                received_at: Time.current - 30.minutes, received_by: receptionist)
        # Blob marqué analysé : aucun job d'analyse mis en file (comme les signatures du jeu).
        parcel.label_photo.attach(ActiveStorage::Blob.create_and_upload!(io: StringIO.new(label_jpeg), filename: "etiquette.jpg", content_type: "image/jpeg",
                                                                         metadata: { "identified" => true, "analyzed" => true }))
        parcel.update!(notified_at: Time.current) if ParcelDesk.notify!(parcel, "parcel_received").positive?
      end

      # NOT-05 : l'hôte de démonstration délègue à un compte dont les identifiants sont remis
      # (demo.accueil) : la vue de l'assistant se montre. Une fois : une délégation retirée en démonstration n'est pas remise.
      def assistant!(host, assistant)
        return if NotificationPreference.exists?(user: host)

        NotificationPreference.create!(user: host, email: true, delegate_user: assistant)
      end

      # Étiquette d'envoi dessinée : fond clair, cadre et barres d'un code inventé.
      def label_jpeg
        require "vips"
        image = (Vips::Image.black(640, 420) + 242).cast(:uchar).mutate do |canvas|
          canvas.draw_rect!(40, 20, 20, 600, 380, fill: false)
          rng(Date.current, "label").then { |random| 48.times { |i| canvas.draw_rect!(30, 60 + (i * 11), 220, random.rand(2..8), 150, fill: true) } }
          canvas.draw_rect!(60, 60, 60, 220, 22, fill: true)
          canvas.draw_rect!(90, 60, 100, 180, 14, fill: true)
        end
        image.jpegsave_buffer(Q: 85, strip: true)
      end

      # Lot 4 (VIS-16) : le type dédié « Prestataire avec accès sensible » exige l'approbation (« Intervenant » non :
      # il surprenait en VIS-01, VIS-04 et VIS-11) ; une visite de demain attend celle de la
      # responsable de l'hôte (demo.admin), tant qu'aucune n'attend.
      def visit_to_approve!(site, host)
        # Une seule fois (aucune visite à approuver encore créée) : l'approbation retirée pendant une démonstration n'est
        # pas remise au passage horaire suivant (ADM-06, audit neutre du 26/11).
        return if Visit.where(status: VisitApproval::STATUS).or(Visit.where.not(approval_decided_at: nil)).exists?

        type = sensitive_type!

        zone = ActiveSupport::TimeZone[ZONE]
        tomorrow = zone.today + 1
        visit = Visit.create!(site: site, host_user: host, created_by: host, visitor_type: type, scheduled_at: zone.local(tomorrow.year, tomorrow.month, tomorrow.day, 10),
                              duration_min: 120, purpose: "Maintenance de la ligne 2", status: VisitApproval::STATUS, participants_count: 1)
        VisitVisitor.create!(visit: visit, visitor: visitor!(rng(tomorrow, "approval"))) # participant « expected », comme VisitBooking
      end

      def sensitive_type!
        VisitorType.find_by(key: SENSITIVE_TYPE[:key]) || begin
          model = VisitorType::DEFAULTS.fetch("contractor")
          type = VisitorType.create!(key: SENSITIVE_TYPE[:key], name_i18n: SENSITIVE_TYPE[:name], flow: model[:flow], position: VisitorType::DEFAULTS.size,
                                     access_profile: model[:access_profile], send_safety_docs: true, task_templates: model[:task_templates],
                                     requires_approval: true)
          type.install_standard_fields!
          type
        end
      end

      # Lot 4 (SECU-08) : compte local de secours de démonstration, rôle « Accueil », verrouillable puis débloquable.
      def lockable_rescue!(role)
        # Adresse au domaine de l'annuaire de l'entité présentée (celui de son administrateur, après la synchronisation) :
        # jamais l'ancien domaine fictif du jeu quand l'annuaire de l'instance en a un autre.
        email = "#{LOCKABLE_MAILBOX}@#{User.find_by(login: "demo.admin")&.email.to_s.split("@", 2).last.presence || "votre-entreprise.example"}"
        user = User.find_by(login: LOCKABLE_LOGIN)
        unless user
          user = User.create!(login: LOCKABLE_LOGIN, name: LOCKABLE_NAME, email: email, source: "local", password: SecureRandom.alphanumeric(24))
          Authentication::Totp.enable!(user)
        end
        user.update_columns(name: LOCKABLE_NAME) unless user.name == LOCKABLE_NAME # rubocop:disable Rails/SkipsModelValidations -- compte gardé par la remise à neuf
        # Compte gardé par la remise à neuf : son adresse du jeu suit le domaine de l'annuaire (une adresse changée par une
        # personne, autre boîte que celle du jeu, n'est jamais touchée).
        user.update_columns(email: email) if user.email.to_s.start_with?("#{LOCKABLE_MAILBOX}@") && user.email != email # rubocop:disable Rails/SkipsModelValidations
        RoleAssignment.find_or_initialize_by(user: user, role: role).update!(source: "manual")
      end

      # Lot 4 (SEC-04) : liste partagée sur le hall, active des deux côtés, et une personne interdite chez l'entité
      # partenaire, signalée à l'entité présentée quand elle arrive dans le hall. Posé une fois : un réglage changé pendant une
      # démonstration n'est pas rétabli par le passage horaire.
      def shared_watchlist!(hall, demo, partner)
        ActsAsTenant.with_tenant(partner) do
          next if WatchlistEntry.exists?

          WatchlistEntry.create!(first_name: "Bruno", last_name: "Inventé", company: "Entreprise Imaginaire SA", kind: "banned",
                                 reason: "Exemple de démonstration : interdit d'accès au hall (fictif).")
          [ demo, partner ].each { |tenant| ActsAsTenant.with_tenant(tenant) { hall.site_tenant_for(tenant).update_settings!(shared_watchlist: true) } }
        end
      end

      # Liste de surveillance (SEC-01) : une personne interdite et une personne VIP, inventées.
      def watchlist!
        return if WatchlistEntry.exists?

        WatchlistEntry.create!(first_name: "Raymond", last_name: "Fictif", company: "Société Inexistante Sàrl", kind: "banned",
                               reason: "Exemple de démonstration : accès refusé après incident (fictif).")
        WatchlistEntry.create!(first_name: "Victoria", last_name: "Exemplaire", kind: "vip",
                               reason: "Exemple de démonstration : accueil par la direction.")
      end
    end
  end
end
