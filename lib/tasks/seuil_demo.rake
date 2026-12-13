# frozen_string_literal: true

namespace :seuil do
  namespace :demo do
    desc "Instance de démonstration seulement (SEUIL_SHOWCASE=1), juste après bin/restore du jeu gelé : " \
         "FROM=<instant du gel, ISO 8601 avec fuseau> ; ramène la journée gelée à maintenant (par morceaux) et décale le reste"
    task recaler: :environment do
      raw = ENV.fetch("FROM", "")
      # Fuseau explicite exigé (ex. 2026-11-28T15:00:00+01:00) : jamais un instant deviné.
      unless raw.match?(/\A\d{4}-\d\d-\d\dT\d\d:\d\d(:\d\d)?(Z|[+-]\d\d:\d\d)\z/)
        abort "seuil:demo:recaler : FROM=<instant du gel> attendu, ISO 8601 avec fuseau (ex. 2026-11-28T15:00:00+01:00)"
      end
      from = ActiveSupport::TimeZone[DemoDateShift::ZONE].iso8601(raw)
      result = DemoDateShift.new(from: from).call
      if result.counts.empty?
        puts "Recalage : rien à faire (FROM=#{from.iso8601} est maintenant)."
      else
        puts "Recalage : gel du #{from.iso8601} ramené à maintenant (#{result.days} jour(s) pour les autres jours)."
        result.counts.sort.each { |table, rows| puts format("  %-34s %6d ligne(s)", table, rows) }
      end
    rescue DemoDateShift::Refused => e
      abort "seuil:demo:recaler refusé : #{e.message}"
    end
  end
end
