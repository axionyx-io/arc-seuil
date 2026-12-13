# frozen_string_literal: true

module Seuil
  # Hôtes autorisés en production (protection DNS rebinding et en-tête Host forgé : la CSP du WebSocket /cable est
  # bâtie sur l'hôte de la requête, G5 PC1). SEUIL_HOST (déjà utilisé pour les liens des e-mails) et
  # SEUIL_EXTRA_HOSTS (liste séparée par des virgules). Absent en production : démarrage refusé, sauf pendant la
  # compilation des fichiers (SECRET_KEY_BASE_DUMMY), qui ne sert aucune requête.
  module Hosts
    class Missing < StandardError; end
    class Invalid < StandardError; end

    # Nom d'hôte nu (aussi utilisé tel quel pour les liens des e-mails) : ni schéma, ni port, ni chemin.
    FORMAT = /\A(?=.{1,253}\z)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*\z/

    module_function

    def from_env(env = ENV)
      hosts = [ env["SEUIL_HOST"], *env.fetch("SEUIL_EXTRA_HOSTS", "").split(",") ].map { |h| h.to_s.strip.downcase }.reject(&:empty?).uniq
      invalid = hosts.reject { |host| host.match?(FORMAT) }
      raise Invalid, "SEUIL_HOST / SEUIL_EXTRA_HOSTS : nom d'hôte nu attendu, sans schéma ni port (#{invalid.join(', ')})" if invalid.any?
      return hosts if hosts.any? || env["SECRET_KEY_BASE_DUMMY"].present?

      raise Missing, "SEUIL_HOST doit nommer l'hôte public d'Arc Seuil en production (config.hosts)"
    end
  end
end
