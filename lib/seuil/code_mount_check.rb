# frozen_string_literal: true

require "json"

module Seuil
  # Montages du code d'Arc Seuil (DISP-05) : le code exécuté par bin/backup et
  # bin/restore avec la clé de signature (scripts, lib/, .git, .env) ne doit être modifiable par AUCUN service. Lit la
  # configuration résolue (`docker compose config --format json`) sur l'entrée standard et liste chaque montage en
  # écriture du dépôt ou d'un de ses sous-dossiers, sauf les dossiers de données tmp/, log/ et storage/. Ruby pur (sans
  # Rails) : `ruby lib/seuil/code_mount_check.rb RACINE_DU_DÉPÔT < config.json` ; code 1 si un montage est en cause.
  class CodeMountCheck
    DATA_DIRS = %w[tmp log storage].freeze

    def initialize(repo)
      @repo = File.expand_path(repo)
    end

    # [[service, source, cible], …] des montages en écriture du code.
    def offending(config)
      config.fetch("services", {}).flat_map do |service, definition|
        Array(definition["volumes"]).filter_map do |volume|
          next unless volume["type"] == "bind" && !volume["read_only"] && code?(volume["source"].to_s)

          [ service, volume["source"], volume["target"] ]
        end
      end
    end

    private

    def code?(source)
      path = File.expand_path(source)
      return false unless path == @repo || path.start_with?("#{@repo}/")

      relative = path.delete_prefix(@repo).delete_prefix("/")
      DATA_DIRS.none? { |dir| relative == dir || relative.start_with?("#{dir}/") }
    end
  end
end

if $PROGRAM_NAME == __FILE__
  config = JSON.parse($stdin.read)
  found = Seuil::CodeMountCheck.new(ARGV.fetch(0)).offending(config)
  found.each { |service, source, target| puts "#{service} : #{source} → #{target} (écriture)" }
  exit(found.empty? ? 0 : 1)
end
