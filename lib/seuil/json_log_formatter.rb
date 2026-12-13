# frozen_string_literal: true

require "json"

module Seuil
  # Journaux structurés (CDC §7.6, ADR-0017) : une ligne JSON par événement, sans donnée personnelle
  # (les messages de l'application ne portent que des identifiants publics et des compteurs ;
  # les paramètres sensibles sont filtrés par config.filter_parameters).
  class JsonLogFormatter < ActiveSupport::Logger::SimpleFormatter
    include ActiveSupport::TaggedLogging::Formatter

    def call(severity, time, progname, message)
      payload = { time: time.utc.iso8601(3), level: severity, progname: progname }.compact
      tags = current_tags
      payload[:request_id] = tags.first if tags.any?
      payload.merge!(normalize(message))
      "#{JSON.generate(payload)}\n"
    end

    private

    def normalize(message)
      case message
      when Hash then message.transform_keys(&:to_sym)
      when Exception then { message: "#{message.class}: #{message.message}", backtrace: Array(message.backtrace).first(5) }
      when String then { message: message.strip }
      else { message: message.inspect }
      end
    end
  end
end
