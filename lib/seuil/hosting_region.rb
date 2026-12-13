# frozen_string_literal: true

require "yaml"

module Seuil
  # Région d'hébergement du stockage des fichiers (RGPD-06, édition Cloud : Suisse ou UE). Vérifiée par la
  # CONFIGURATION, jamais par une déclaration : avec SEUIL_STORAGE_SERVICE=cloud, la région SEUIL_S3_REGION doit être
  # une région admise de config/hosting_regions.yml (pays CH ou UE), et l'hôte de SEUIL_S3_ENDPOINT celui du fournisseur
  # pour cette région (ou un hôte interne sans domaine, avec SEUIL_S3_INTERNAL=1) ; en production, le démarrage est refusé sinon
  # (config/initializers/hosting_region.rb). Stockage local (Community) : sans objet, le client héberge lui-même.
  # Les sauvegardes sont écrites dans un dossier local : leur copie hors site n'est pas connue de l'application et se
  # vérifie au contrat du prestataire (registre des sous-traitants de l'édition Cloud).
  module HostingRegion
    TABLE = File.expand_path("../../config/hosting_regions.yml", __dir__)
    # Suisse et les 27 États membres de l'UE.
    COUNTRIES = %w[CH AT BE BG CY CZ DE DK EE ES FI FR GR HR HU IE IT LT LU LV MT NL PL PT RO SE SI SK].freeze

    class Refused < StandardError; end

    Result = Data.define(:applicable, :ok, :region, :country, :place, :provider, :reason)

    module_function

    def table = YAML.safe_load_file(TABLE)
    def regions = table.fetch("regions")
    def providers = table.fetch("providers")

    # Hôte attendu du point d'accès pour la région (nil si le fournisseur n'est pas décrit).
    def expected_host(entry, region)
      format(providers.dig(entry["provider"], "endpoint").to_s, region: region).presence
    end

    # nil si l'hôte du point d'accès convient, sinon la raison du refus.
    def endpoint_problem(env, entry, region)
      raw = env["SEUIL_S3_ENDPOINT"].to_s.strip
      if raw.empty?
        return nil if providers.dig(entry["provider"], "default")

        return "SEUIL_S3_ENDPOINT vide pour #{entry['provider']} (point d'accès obligatoire)"
      end
      host = URI.parse(raw).host.to_s.downcase
      # Hôte interne sans domaine (stockage sur le réseau de l'instance) : admis SEULEMENT sur réglage explicite, car un
      # nom court peut être complété par le domaine de recherche du résolveur et viser un stockage hors région.
      return nil if env["SEUIL_S3_INTERNAL"] == "1" && host.match?(/\A[a-z0-9-]+\z/)
      return nil if host == expected_host(entry, region)

      "point d'accès « #{host} » : ce n'est pas celui de #{entry['provider']} pour #{region} (#{expected_host(entry, region)})"
    rescue URI::InvalidURIError
      "SEUIL_S3_ENDPOINT illisible"
    end

    def check(env = ENV)
      unless env.fetch("SEUIL_STORAGE_SERVICE", "local") == "cloud"
        return Result.new(applicable: false, ok: true, region: nil, country: nil, place: nil, provider: nil, reason: "stockage local")
      end

      region = env["SEUIL_S3_REGION"].to_s.strip
      entry = regions[region]
      reason = if region.empty? then "SEUIL_S3_REGION vide"
      elsif entry.nil? then "région « #{region} » absente de config/hosting_regions.yml"
      elsif !COUNTRIES.include?(entry["country"]) then "région « #{region} » hors Suisse et UE (#{entry['country']})"
      else endpoint_problem(env, entry, region)
      end
      Result.new(applicable: true, ok: reason.nil?, region: region, country: entry&.dig("country"), place: entry&.dig("place"),
                 provider: entry&.dig("provider"), reason: reason)
    end

    def check!(env = ENV)
      result = check(env)
      raise Refused, "RGPD-06 : stockage hors Suisse et UE refusé — #{result.reason}" unless result.ok

      result
    end
  end
end
