# frozen_string_literal: true

require "yaml"

module Seuil
  module Seeds
    # Jeu de démonstration Acme SA / Globex SA (idempotent).
    class Demo
      DIRECTORY = Rails.root.join("db/seeds/directory.yml")

      def run
        roles = Seuil::Permissions.install_built_in_roles!.index_by(&:key)
        acme = tenant!("acme", "Acme SA", colors: { "primary" => "#1f4e79", "accent" => "#f2a900" })
        globex = tenant!("globex", "Globex SA", colors: { "primary" => "#2e7d32", "accent" => "#ffb300" })
        tenants = { "acme" => acme, "globex" => globex }

        acme_hq = site!("Acme SA — siège", "Rue de l'Industrie 12, 1400 Yverdon-les-Bains", [ [ acme, true ] ])
        globex_hq = site!("Globex SA — siège", "Avenue des Alpes 3, 1950 Sion", [ [ globex, true ] ])
        hall = site!("Hall commun", "Place de la Gare 1, 1003 Lausanne", [ [ acme, false ], [ globex, false ] ])

        kiosk!(acme_hq, "Tablette accueil Acme")
        kiosk!(globex_hq, "Tablette accueil Globex")
        kiosk!(hall, "Tablette hall commun")

        directory = YAML.safe_load_file(DIRECTORY)
        groups = directory.fetch("groups").index_by { |g| g["dn"] }
        users = directory.fetch("users").index_by { |u| u["login"] }

        groups.each_value do |group|
          tenant = tenants.fetch(group["tenant"])
          ActsAsTenant.with_tenant(tenant) do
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

        users.each_value { |attrs| user!(attrs) }
        users.each_value do |attrs|
          user = User.find_by!(login: attrs["login"])
          user.update!(manager: User.find_by(login: attrs["manager"])) if attrs["manager"]
          attrs.fetch("groups", []).each do |dn|
            group = groups.fetch(dn)
            assign!(tenants.fetch(group["tenant"]), user, roles.fetch(group["role"]), dn)
          end
        end

        business!(acme, acme_hq, hall)
        business!(globex, globex_hq, hall)

        puts "Seeds : #{Tenant.count} entités, #{Site.count} sites, #{Kiosk.count} kiosques, #{User.count} utilisateurs"
      end

      private

      def tenant!(slug, name, colors:)
        tenant = Tenant.find_or_initialize_by(slug: slug)
        tenant.update!(name: name, colors: colors, locales: %w[fr de en], default_locale: "fr",
                       privacy_text: { "fr" => "Vos données sont traitées par #{name} pour la gestion de votre visite.",
                                       "de" => "Ihre Daten werden von #{name} zur Verwaltung Ihres Besuchs verarbeitet.",
                                       "en" => "Your data is processed by #{name} to manage your visit." })
        tenant
      end

      def site!(name, address, tenants)
        site = Site.find_or_initialize_by(name: name)
        site.update!(address: address, time_zone: "Europe/Zurich")
        tenants.each do |tenant, primary|
          site.site_tenants.find_or_initialize_by(tenant: tenant).update!(primary: primary)
        end
        site
      end

      def kiosk!(site, name)
        site.kiosks.find_or_create_by!(name: name)
      end

      def user!(attrs)
        user = User.find_or_initialize_by(login: attrs["login"])
        # Un GUID réel posé par une connexion à l'annuaire (user.relinked) n'est jamais écrasé par le GUID fictif du seed.
        user.update!(ad_guid: user.ad_guid.presence || attrs["guid"], name: attrs["name"], email: attrs["email"], department: attrs["department"],
                     phone: attrs["phone"], active: !attrs["disabled"], source: "ldap", last_synced_at: Time.current)
        user
      end

      # Paramétrage métier de démonstration (lot 1) : textes des sites, règlement de sécurité, carnet d'adresses et
      # visites du jour. Les visites sont créées pour le jour du lancement s'il n'y en a encore aucune ce jour-là :
      # relancer `bin/rails db:seed` un autre jour remet des visiteurs attendus au kiosque. Aucun e-mail n'est envoyé.
      def business!(tenant, own_site, hall)
        ActsAsTenant.with_tenant(tenant) do
          name = tenant.name
          own_site.site_tenant_for(tenant).update_settings!(default_site: true, texts: SITE_TEXTS.merge(
            "welcome" => { "fr" => "Bienvenue chez #{name}", "de" => "Willkommen bei #{name}", "en" => "Welcome to #{name}" }
          ))
          hall.site_tenant_for(tenant).update_settings!(texts: SITE_TEXTS)
          unless Policy.current_for("safety")
            Policy.create!(kind: "safety", version: Policy.next_version("safety"), active: true, validity_days: 365,
                           title_i18n: { "fr" => "Consignes de sécurité", "de" => "Sicherheitshinweise", "en" => "Safety instructions" },
                           body_i18n: SAFETY_BODY)
          end
          demo_visits!(tenant, own_site)
          demo_staff!(own_site)
          demo_returning!(own_site) if tenant.slug == "acme"
        end
      end

      # Employés déclarés sur le site (V2-1) : sur la liste d'urgence sans pointage ; seulement si le site n'en a aucun.
      DEMO_STAFF = [ [ "Paul Durand", "Logistique" ], [ "Léa Roux", "Accueil" ], [ "Sami Keller", "Atelier" ] ].freeze

      # Visiteur déjà venu (V2-2) : passage clos il y a 3 jours, sans rendez-vous aujourd'hui (« Je suis déjà venu·e »).
      def demo_returning!(site)
        email = "jean.specimen@exemple.example"
        return if Visitor.exists?(email_digest: Visitor.email_digest_for(email))

        visitor = Visitor.create!(salutation: "mr", first_name: "Jean", last_name: "Specimen", company: "Specimen Conseil", email: email)
        at = 3.days.ago.change(hour: 9)
        visit = Visit.create!(site: site, host_user: User.find_by!(login: "d.favre"), visitor_type: VisitorType.find_by!(key: "visitor"),
                              scheduled_at: at, duration_min: 60, status: "left", created_by: User.find_by!(login: "a.martin"))
        VisitVisitor.create!(visit: visit, visitor: visitor, status: "left")
        CheckIn.create!(visit: visit, visitor: visitor, site: site, arrived_at: at, left_at: at + 1.hour, origin: "desk")
      end

      def demo_staff!(site)
        return if SiteStaff.where(site: site).exists?

        DEMO_STAFF.each { |name, department| SiteStaff.create!(site: site, name: name, department: department) }
      end

      SITE_TEXTS = {
        "waiting_area" => { "fr" => "Salon d'accueil, rez-de-chaussée", "de" => "Empfangslounge, Erdgeschoss", "en" => "Reception lounge, ground floor" },
        "instructions" => { "fr" => "Votre hôte vient vous chercher : restez au salon d'accueil.",
                            "de" => "Ihre Gastgeberin oder Ihr Gastgeber holt Sie ab: Bitte warten Sie in der Empfangslounge.",
                            "en" => "Your host will come to collect you: please wait in the reception lounge." },
        # Consigne de badge : au récapitulatif seulement si le visiteur reçoit un badge.
        "badge_instructions" => { "fr" => "Gardez votre badge visible pendant toute la visite.",
                                  "de" => "Tragen Sie Ihren Badge während des ganzen Besuchs sichtbar.",
                                  "en" => "Keep your badge visible throughout your visit." }
      }.freeze

      SAFETY_BODY = {
        "fr" => "## En cas d'alarme\n\nSuivez les **issues de secours** et rejoignez le point de rassemblement.\n\n- Ne prenez pas l'ascenseur.\n- Restez avec votre hôte.",
        "de" => "## Bei Alarm\n\nFolgen Sie den **Notausgängen** zum Sammelplatz.\n\n- Benutzen Sie keinen Aufzug.\n- Bleiben Sie bei Ihrer Gastgeberin oder Ihrem Gastgeber.",
        "en" => "## If the alarm sounds\n\nFollow the **emergency exits** to the assembly point.\n\n- Do not use the lift.\n- Stay with your host."
      }.freeze

      # [prénom, nom, entreprise, hôte (login), heure, type, carnet privé de l'hôte ?, civilité (V2-4)] ; noms de
      # scientifiques, fictifs ici.
      DEMO_VISITS = {
        "acme" => [ [ "Marie", "Curie", "Radium SA", "d.favre", "10:00", "visitor", false, "ms" ],
                    [ "Lise", "Meitner", "Fission GmbH", "a.martin", "14:00", "contractor", false, "ms" ],
                    [ "Ada", "Lovelace", "Analytical Engines Ltd", "d.favre", "16:30", "visitor", true, nil ] ],
        "globex" => [ [ "Niels", "Bohr", "Copenhague Conseil", "g.meier", "11:00", "visitor", false, "mr" ] ]
      }.freeze

      def demo_visits!(tenant, site)
        zone = ActiveSupport::TimeZone[site.time_zone]
        today = zone.today
        return if Visit.where(scheduled_at: zone.local(today.year, today.month, today.day).all_day).exists?

        DEMO_VISITS.fetch(tenant.slug, []).each do |first, last, company, login, time, type, personal, salutation|
          host = User.find_by!(login: login)
          email = "#{first}.#{last}@exemple.example".downcase
          visitor = Visitor.match_in(personal ? Visitor.owned_by(host) : Visitor.shared, "last_name" => last, "first_name" => first, "email" => email) ||
                    Visitor.create!(first_name: first, last_name: last, company: company, email: email, owner_user: personal ? host : nil)
          visitor.update!(salutation: salutation) if salutation && visitor.salutation.blank?
          hour, minute = time.split(":").map(&:to_i)
          visit = Visit.create!(site: site, host_user: host, created_by: host, visitor_type: VisitorType.find_by!(key: type),
                                scheduled_at: zone.local(today.year, today.month, today.day, hour, minute), duration_min: 60,
                                purpose: "Démonstration", status: "expected")
          VisitVisitor.create!(visit: visit, visitor: visitor)
        end
      end

      def assign!(tenant, user, role, dn)
        ActsAsTenant.with_tenant(tenant) do
          RoleAssignment.find_or_initialize_by(user: user, role: role).update!(source: "ad_group", ad_group_dn: dn)
        end
      end
    end
  end
end
