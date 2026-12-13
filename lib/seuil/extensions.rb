# frozen_string_literal: true

module Seuil
  # Points d'extension nommés du cœur (ADR-0020, CDC §3.2-3.3) pour le moteur privé `seuil-cloud` : inscription,
  # facturation, console de la plateforme et envoi au nom de la plateforme. Le cœur n'importe JAMAIS de code Cloud :
  # un moteur s'enregistre ici à son chargement (`Seuil::Extensions.register(:billing, MonImplémentation)`), et chaque
  # point a une implémentation nulle, celle de l'édition Community (aucune inscription publique, aucune facturation,
  # aucune suspension, aucune console, envoi par l'adaptateur de l'entité). Les routes d'un moteur se montent par
  # `Seuil::Extensions.mount(Engine, at: "/cloud")`, lues par config/routes.rb.
  module Extensions
    POINTS = %i[signup billing console platform_delivery].freeze
    Unknown = Class.new(ArgumentError)

    # Facturation de l'édition Community : rien n'est facturé ni suspendu.
    module NullBilling
      module_function

      # Une entité suspendue (impayé) passe en lecture seule ; la liste d'urgence et l'évacuation restent TOUJOURS
      # ouvertes (CDC §3.2, plan du lot 4 : « une suspension ne coupe jamais la liste d'urgence »).
      def suspended?(_tenant) = false
      def quota_reached?(_tenant, _resource) = false
    end

    # Inscription publique : absente de l'édition Community (les entités se créent par l'administration du serveur).
    module NullSignup
      module_function

      def available? = false
    end

    # Console de la plateforme : absente ; jamais d'accès aux données des visiteurs (CDC §4.1).
    module NullConsole
      module_function

      def available? = false
    end

    # Envoi au nom de la plateforme : absent ; l'entité envoie par ses propres adaptateurs (tenants.settings).
    module NullPlatformDelivery
      module_function

      def adapter_name(_domain, _tenant) = nil
    end

    DEFAULTS = { signup: NullSignup, billing: NullBilling, console: NullConsole, platform_delivery: NullPlatformDelivery }.freeze

    module_function

    def register(point, implementation)
      check!(point)
      registry[point.to_sym] = implementation
    end

    def for(point)
      check!(point)
      registry.fetch(point.to_sym, DEFAULTS.fetch(point.to_sym))
    end

    def registered?(point) = registry.key?(point.to_sym)

    def mount(engine, at:)
      mounts << [ engine, at ]
    end

    def mounts = (@mounts ||= [])

    # Pour les specs seulement : retour à l'édition Community.
    def reset!
      @registry = {}
      @mounts = []
    end

    def registry = (@registry ||= {})

    def check!(point)
      raise Unknown, "point d'extension inconnu : #{point}" unless POINTS.include?(point.to_sym)
    end
  end
end
