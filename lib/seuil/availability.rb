# frozen_string_literal: true

module Seuil
  # Calcul de disponibilité de l'édition Cloud (DISP-01) à partir des mesures d'une sonde EXTERNE (script/ops/sonde-
  # disponibilite.sh, une ligne JSON par mesure : {"at": "...Z", "ok": true, "ms": 120, "check": "up", "code": "200"}).
  #
  # Règle de calcul (proposée, valeurs dans config/availability.yml, « à confirmer par Axionyx » sauf la cible du CDC) :
  # - seules comptent les minutes des heures ouvrées (jours, heures, fuseau du contrat), jours fériés exclus ;
  # - une minute est « indisponible » si une mesure de cette minute a échoué (la sonde confirme déjà par un second essai),
  #   « disponible » si toutes ses mesures ont réussi, « non mesurée » sans mesure ; un code « 000 » (hôte injoignable)
  #   ou 5xx est toujours un échec, même si la ligne dit « ok » ;
  # - une ligne illisible du journal est comptée (« rejected_lines » du rapport, affichée sur la page d'état) ; si elle
  #   porte une heure lisible, sa minute compte comme INDISPONIBLE (au détriment de l'hébergeur, jamais du client) : une
  #   panne ne disparaît jamais de la mesure parce que sa ligne est mal formée (revues de code et review de a56ada4) ;
  # - une maintenance annoncée au moins `maintenance_notice_hours` à l'avance est hors mesure ; annoncée plus tard, elle
  #   compte comme indisponibilité ;
  # - disponibilité = minutes disponibles / minutes mesurées ; le mois n'est jugé que si la couverture (minutes mesurées /
  #   minutes ouvrées hors maintenance) atteint `min_coverage_percent`, sinon « mesure insuffisante » : une sonde en panne
  #   ne fabrique jamais un 100 %.
  # Aucune donnée personnelle : la sonde ne lit que les pages de santé.
  class Availability
    Sample = Data.define(:at, :ok)
    Maintenance = Data.define(:from, :to, :announced_at)
    Incident = Data.define(:from, :to, :minutes)

    def self.config
      @config ||= Rails.application.config_for(:availability).deep_symbolize_keys
    end

    Journal = Data.define(:samples, :rejected)
    AT_PATTERN = /"at"\s*:\s*"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ)"/

    # Journal de la sonde → mesures lisibles + nombre de lignes rejetées (les lignes vides ne comptent pas).
    def self.read_journal(io)
      rejected = 0
      samples = io.each_line.filter_map do |line|
        next if line.strip.empty?

        sample = parse_line(line)
        next sample if sample

        rejected += 1
        salvaged_failure(line)
      end
      Journal.new(samples: samples, rejected: rejected)
    end

    def self.parse_samples(io) = read_journal(io).samples

    def self.parse_line(line)
      data = JSON.parse(line)
      return nil unless data.is_a?(Hash) && data["at"].is_a?(String) && [ true, false ].include?(data["ok"])

      code = data["code"].to_s
      failed_code = code == "000" || code == "0" || code.match?(/\A5\d\d\z/)
      Sample.new(at: Time.iso8601(data["at"]).utc, ok: data["ok"] && !failed_code)
    rescue JSON::ParserError, ArgumentError, TypeError
      nil
    end

    # Ligne illisible mais datée : minute indisponible.
    def self.salvaged_failure(line)
      at = line[AT_PATTERN, 1] or return nil
      Sample.new(at: Time.iso8601(at).utc, ok: false)
    rescue ArgumentError
      nil
    end
    private_class_method :parse_line, :salvaged_failure

    def self.parse_maintenances(list)
      Array(list).map do |item|
        item = item.to_h.stringify_keys
        Maintenance.new(from: Time.iso8601(item.fetch("from")).utc, to: Time.iso8601(item.fetch("to")).utc,
                        announced_at: Time.iso8601(item.fetch("announced_at")).utc)
      end
    end

    def initialize(samples:, maintenances: [], rejected: 0, config: self.class.config)
      @config = config
      @rejected = rejected
      @zone = ActiveSupport::TimeZone[config.fetch(:time_zone)] or raise ArgumentError, "fuseau inconnu"
      @status = minute_status(samples)
      @maintenances = maintenances
    end

    # Rapport d'un mois (« 2026-12 ») : minutes, pourcentage, incidents, verdict.
    def report(month)
      first = @zone.parse("#{month}-01 00:00")
      counts = Hash.new(0)
      incidents = []
      current = nil
      each_business_minute(first, first.next_month) do |minute|
        state = state_at(minute)
        counts[state] += 1
        # Un incident = minutes indisponibles contiguës ; la nuit ou une maintenance le coupent.
        if state == :down && current && current[:to] == minute
          current[:to] = minute + 60
        elsif state == :down
          incidents << current if current
          current = { from: minute, to: minute + 60 }
        elsif current
          incidents << current
          current = nil
        end
      end
      incidents << current if current
      verdict(month, counts, incidents.map { |i| Incident.new(from: i[:from], to: i[:to], minutes: ((i[:to] - i[:from]) / 60).round) })
    end

    private

    def verdict(month, counts, incidents)
      measured = counts[:up] + counts[:down]
      expected = measured + counts[:unknown]
      coverage = expected.zero? ? 0.0 : (100.0 * measured / expected)
      percent = measured.zero? ? nil : (100.0 * counts[:up] / measured)
      enough = coverage >= @config.fetch(:min_coverage_percent)
      status = if !enough then "insufficient_data"
      elsif percent >= @config.fetch(:target_percent) then "met"
      else "missed"
      end
      { month: month, target_percent: @config.fetch(:target_percent), availability_percent: percent&.round(3),
        coverage_percent: coverage.round(2), status: status, rejected_lines: @rejected, minutes: { business: expected + counts[:excluded], measured: measured,
                                                                        up: counts[:up], down: counts[:down],
                                                                        unknown: counts[:unknown], maintenance: counts[:excluded] },
        incidents: incidents.map { |i| { from: i.from.utc.iso8601, to: i.to.utc.iso8601, minutes: i.minutes } } }
    end

    def state_at(minute)
      return :excluded if planned_maintenance?(minute)
      return :down if late_maintenance?(minute)

      @status.fetch(minute.to_i / 60, :unknown)
    end

    def planned_maintenance?(minute)
      @maintenances.any? { |m| minute >= m.from && minute < m.to && m.announced_at <= m.from - notice }
    end

    def late_maintenance?(minute)
      @maintenances.any? { |m| minute >= m.from && minute < m.to && m.announced_at > m.from - notice }
    end

    def notice = @config.fetch(:maintenance_notice_hours).hours

    # Minute (époque / 60) → :up ou :down ; un seul échec dans la minute la rend indisponible.
    def minute_status(samples)
      samples.each_with_object({}) do |sample, status|
        key = sample.at.to_i / 60
        status[key] = sample.ok && status[key] != :down ? :up : :down
      end
    end

    def each_business_minute(from, to)
      start_h, start_m = @config.fetch(:business_hours).first.split(":").map(&:to_i)
      end_h, end_m = @config.fetch(:business_hours).last.split(":").map(&:to_i)
      holidays = Array(@config[:holidays]).map(&:to_s)
      day = from.to_date
      while day < to.to_date
        if Array(@config.fetch(:business_days)).include?(day.cwday) && !holidays.include?(day.iso8601)
          minute = @zone.local(day.year, day.month, day.day, start_h, start_m)
          stop = @zone.local(day.year, day.month, day.day, end_h, end_m)
          while minute < stop
            yield minute
            minute += 60
          end
        end
        day += 1
      end
    end
  end
end
