# frozen_string_literal: true

module Seuil
  # Registre des adaptateurs (ADR-0011) : chaque domaine (annuaire, contrôle d'accès, Wi-Fi,
  # impression, SMS, messagerie, intranet, Teams) expose une interface `Base`, une implémentation `Fake`
  # pour les tests et les implémentations réelles. Le choix vient de config/seuil.yml (ENV), et
  # peut être surchargé par entité (édition Cloud).
  #
  #   Seuil::Adapters.for(:directory)            → Seuil::Adapters::Directory::Fake (par défaut)
  #   Seuil::Adapters.for(:directory, name: "ldap")
  module Adapters
    DOMAINS = %i[directory access_control wifi printing sms messaging intranet teams mailbox].freeze

    class UnknownAdapter < StandardError; end

    # Adaptateurs de SIMULATION, refusés en production hors démonstration : le factice de chaque domaine, et le SMS remis
    # par e-mail de l'instance de démonstration (Sms::DemoEmail, refonte visuelle 27/11, point 18).
    SIMULATED_NAMES = %w[fake demo_email].freeze

    module_function

    def simulated_name?(name) = SIMULATED_NAMES.include?(name.to_s)

    # SMS remis par e-mail de la démonstration (réglage seul, aucun adaptateur construit : écrans d'urgence et de borne).
    def demo_email_sms?(tenant: nil) = Seuil::Demo.enabled? && name_for(:sms, tenant: tenant) == "demo_email"

    def for(domain, name: nil, tenant: nil, **options)
      domain = domain.to_sym
      raise UnknownAdapter, "domaine inconnu : #{domain}" unless DOMAINS.include?(domain)

      name ||= name_for(domain, tenant: tenant)
      klass = "Seuil::Adapters::#{domain.to_s.camelize}::#{name.to_s.camelize}".safe_constantize
      raise UnknownAdapter, "adaptateur #{domain}/#{name} introuvable" if klass.nil?

      # Réglages propres à l'entité quand l'adaptateur en connaît (compte de passerelle SMS, INT-12) ; sinon ceux de la
      # plateforme.
      options = klass.tenant_options(tenant).merge(options) if tenant && klass.respond_to?(:tenant_options)
      klass.new(**options)
    end

    # Le domaine et l'adaptateur existent-ils ? (surcharge par entité, Tenant#settings)
    def known?(domain, name)
      return false unless DOMAINS.include?(domain.to_s.to_sym) && name.to_s.match?(/\A[a-z][a-z0-9_]*\z/) && name.to_s != "base"

      # Un adaptateur du domaine seulement (INT-12) : ni une classe de valeur (MessageRef, Credential), ni un module.
      klass = "Seuil::Adapters::#{domain.to_s.camelize}::#{name.to_s.camelize}".safe_constantize
      klass.is_a?(Class) && klass < "Seuil::Adapters::#{domain.to_s.camelize}::Base".constantize
    end

    # Nom configuré de l'adaptateur d'un domaine (pour une entité) : d'abord le choix de l'entité (Tenant#settings),
    # puis l'envoi au nom de la plateforme (point d'extension :platform_delivery de l'édition Cloud, rien dans l'édition
    # Community), puis la configuration du serveur. Sans rien de tout cela : « none » (non relié) en production, jamais
    # une simulation qui passerait pour un envoi réel ; le factice en développement et en test.
    def name_for(domain, tenant: nil, production: Rails.env.production?)
      (tenant_override(tenant, domain) || platform_delivery(tenant, domain, production: production) ||
        Seuil.config.dig(:adapters, domain.to_sym) || (production ? "none" : "fake")).to_s
    end

    # Simulation refusée à l'usage : en production, sauf l'instance de démonstration (SEUIL_DEMO_MODE=1, Seuil::Demo :
    # bandeau sur chaque écran, entités fictives seulement), où les intégrations simulées doivent être EXERÇABLES (audit
    # neutre du 26/11 : 11 ROUGE « aucune version simulée dans la démo »). Chaque envoi simulé y est marqué comme tel
    # (notifications.simulated), jamais présenté comme réel.
    def simulation_refused?(production: Rails.env.production?) = production && !Seuil::Demo.simulations_allowed?

    # Adaptateur que la plateforme propose pour ce domaine : seulement un adaptateur connu du domaine, et jamais le
    # factice en production (la garde du démarrage, production_guard!, ne lit que la configuration du serveur).
    def platform_delivery(tenant, domain, production: Rails.env.production?)
      return nil if tenant.nil?

      name = Seuil::Extensions.for(:platform_delivery).adapter_name(domain.to_sym, tenant)&.to_s
      return nil if name.nil? || !known?(domain, name)
      return nil if simulation_refused?(production: production) && simulated_name?(name)

      name
    end

    # État affiché d'une intégration (G5 : jamais de faux « connecté ») : nom de l'adaptateur et simulation ou non.
    # Une simulation (factice, ou connecteur réel pointé sur le simulateur fourni) n'est jamais présentée comme réelle.
    def describe(domain, tenant: nil)
      adapter = self.for(domain, tenant: tenant)
      { domain: domain.to_s, adapter: name_for(domain, tenant: tenant), label: adapter.label, simulated: adapter.simulated?,
        mode: adapter.mode }
    rescue StandardError => e # adaptateur inconnu, configuration absente ou mal formée (URI invalide…) : jamais une 500
      { domain: domain.to_s, adapter: name_for(domain, tenant: tenant), label: nil, simulated: false, mode: "misconfigured",
        error: e.class.name.demodulize }
    end

    # Remise possible par ce domaine (avis Teams, SMS) ? Jamais vers un système non relié ou mal configuré ; en
    # production, jamais vers une simulation (revue de 1487bf9, MEDIUM : un factice répondrait « envoyé » et l'hôte ou le
    # visiteur ne serait jamais prévenu). Les appelants se replient alors sur l'e-mail.
    def deliverable?(domain, tenant: nil)
      mode = describe(domain, tenant: tenant)[:mode]
      return false if %w[none misconfigured].include?(mode)

      !(simulation_refused? && mode == "simulated")
    end

    # Règle lue sur le RÉGLAGE seul, sans construire l'adaptateur (écran d'urgence, DISP-02 : la liste d'urgence n'appelle
    # aucun adaptateur, même pour savoir s'il est relié) : ni « none », ni le factice en production. Un adaptateur mal
    # réglé passe ici ; l'envoi lui-même le refuse (deliverable?).
    def configured?(domain, tenant: nil)
      name = name_for(domain, tenant: tenant)
      name != "none" && !(simulation_refused? && simulated_name?(name))
    end

    # Même règle sur un adaptateur déjà construit pour la remise (avec ses options, ex. délai court de l'évacuation).
    def usable?(adapter)
      adapter.mode != "none" && !(simulation_refused? && adapter.simulated?)
    end

    # Domaines dont l'adaptateur factice est refusé au démarrage en production : TOUS (G5 Axionyx du 14/11 09h13 pour
    # Teams et le SMS, généralisée le 14/11 10h10, revue Axionyx de 75b7118) — un envoi simulé passerait pour
    # réel, l'annuaire factice ouvrirait la connexion à des mots de passe versionnés. Sans réglage, la production prend
    # « none » (non relié) là où le domaine en a un.
    FAKE_REFUSED_IN_PRODUCTION = DOMAINS
    class FakeInProduction < StandardError; end

    # Seule exception : le mode démonstration (SEUIL_DEMO_MODE=1, Seuil::Demo), bandeau sur chaque écran et entités
    # fictives seulement.
    def production_guard!(production: Rails.env.production?, demo: Seuil::Demo.enabled?)
      return unless production

      FAKE_REFUSED_IN_PRODUCTION.each do |domain|
        name = Seuil.config.dig(:adapters, domain).to_s
        # Adaptateur absent ou inconnu (pas de « none » pour ce domaine, faute de frappe) : refus au démarrage avec un
        # message clair, jamais une erreur à l'usage (revue Axionyx de 8054083, LOW).
        unless name == "fake" || known?(domain, name)
          raise FakeInProduction, "SEUIL_#{domain.to_s.upcase}_ADAPTER=#{name.presence || '(vide)'} inconnu en production : " \
                                  "réglez un adaptateur de ce domaine (docs/installation.md)."
        end
        next unless simulated_name?(name)
        next if demo # mode démonstration : la simulation seule est permise, jamais un adaptateur inconnu (revue de 47497e0)

        raise FakeInProduction, "SEUIL_#{domain.to_s.upcase}_ADAPTER=#{name} refusé en production : un envoi simulé passerait pour " \
                                "réel. Réglez le connecteur réel, ou « none » pour ne pas relier ce domaine quand il en a un (docs/installation.md)."
      end
      Seuil::Demo.guard!(enabled: true) if demo
    end

    # Choix de l'entité (Tenant#settings) ; jamais le factice en production (même règle que production_guard!).
    def tenant_override(tenant, domain)
      return nil if tenant.nil? || !tenant.respond_to?(:settings)
      return nil if simulation_refused? && simulated_name?(tenant.settings&.dig("adapters", domain.to_s))

      tenant.settings&.dig("adapters", domain.to_s)
    end
  end
end
