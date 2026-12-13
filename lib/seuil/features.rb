# frozen_string_literal: true

module Seuil
  # Indicateurs de fonctionnalité (ADR-0020, CDC §3.3) : l'édition Cloud active ses modules sans que le cœur en dépende.
  # Liste FERMÉE ; tous désactivés par défaut (édition Community). Activés par SEUIL_FEATURES (noms séparés par des
  # virgules) ou par un moteur au démarrage (`Seuil::Features.enable!`). Un nom inconnu est refusé : une faute de frappe
  # n'active jamais rien en silence.
  module Features
    KNOWN = %i[cloud_signup cloud_billing cloud_console platform_delivery].freeze
    Unknown = Class.new(ArgumentError)

    module_function

    def enabled?(name)
      check!(name)
      enabled.include?(name.to_sym)
    end

    def enable!(name)
      check!(name)
      enabled << name.to_sym
    end

    # Pour les specs seulement : retour à la configuration de l'environnement.
    def reset!
      @enabled = nil
    end

    def enabled
      @enabled ||= Set.new(ENV.fetch("SEUIL_FEATURES", "").split(",").map(&:strip).reject(&:empty?).map(&:to_sym).tap do |names|
        unknown = names - KNOWN
        raise Unknown, "SEUIL_FEATURES : indicateur inconnu #{unknown.join(', ')}" if unknown.any?
      end)
    end

    def check!(name)
      raise Unknown, "indicateur inconnu : #{name}" unless KNOWN.include?(name.to_sym)
    end
  end
end
