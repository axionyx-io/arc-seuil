# frozen_string_literal: true

require "net/http"

module Seuil
  module Http
    # Verbes HTTP permis aux contrats d'interface des adaptateurs (config/exos_contract.yml, unifi_contract.yml,
    # sms_contract.yml). Liste FERMÉE, partagée par les trois (défense en profondeur, Axionyx 09/12 19:42Z) : le verbe
    # d'un contrat ne désigne jamais une constante Ruby par son nom (Net::HTTP.const_get(« File ») rendait la classe
    # File). Un verbe hors liste est refusé au CHARGEMENT du contrat, avec le fichier et l'entrée en cause, jamais à la
    # première requête. Fichier séparé de lib/seuil/http.rb (modifié en parallèle par le lot d'installation).
    module Verbs
      ALLOWED = %w[GET HEAD POST PUT PATCH DELETE].freeze
      REQUESTS = {
        "GET" => Net::HTTP::Get, "HEAD" => Net::HTTP::Head, "POST" => Net::HTTP::Post,
        "PUT" => Net::HTTP::Put, "PATCH" => Net::HTTP::Patch, "DELETE" => Net::HTTP::Delete
      }.freeze

      class UnknownVerb < ArgumentError; end

      module_function

      # Contrat lu d'un fichier YAML (clés en symboles, gelé), vérifié avant tout usage.
      def load_contract(path)
        check_contract!(YAML.safe_load_file(path).deep_symbolize_keys.freeze, source: path)
      end

      # Chaque entrée qui porte « method » (à toute profondeur) doit nommer un verbe de la liste. Rend le contrat.
      def check_contract!(contract, source:)
        each_method(contract) do |where, verb|
          next if ALLOWED.include?(verb.to_s.upcase)

          raise UnknownVerb, "contrat #{relative(source)} : verbe HTTP #{verb.to_s.inspect} hors liste (#{where}) ; " \
                             "permis : #{ALLOWED.join(', ')}"
        end
        contract
      end

      # Classe de requête Net::HTTP du verbe, par la liste seulement (jamais par son nom).
      def request_class(verb)
        REQUESTS.fetch(verb.to_s.upcase) { raise UnknownVerb, "verbe HTTP #{verb.to_s.inspect} hors liste ; permis : #{ALLOWED.join(', ')}" }
      end

      def each_method(node, path = [], &block)
        case node
        when Hash
          yield (path.empty? ? "racine" : path.join(".")), node[:method] if node.key?(:method)
          node.each { |key, value| each_method(value, path + [ key ], &block) unless key == :method }
        when Array
          node.each_with_index { |value, index| each_method(value, path + [ index ], &block) }
        end
      end

      def relative(source)
        source.to_s.delete_prefix("#{Rails.root}/")
      end
      private_class_method :each_method, :relative
    end
  end
end
