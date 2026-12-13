# frozen_string_literal: true

require "erb"

module Seuil
  class Availability
    # Page d'état publique de l'édition Cloud (DISP-01) : HTML statique, sans script, à servir HORS de l'instance mesurée
    # (sinon elle tomberait avec elle). État courant (dernière mesure de moins de 5 minutes), disponibilité du mois en
    # cours et des deux précédents, incidents du mois, maintenances annoncées à venir. Français et anglais.
    class StatusPage
      FRESH = 5.minutes

      LABELS = { "operational" => [ "Service opérationnel", "All systems operational" ],
                 "outage" => [ "Incident en cours", "Ongoing incident" ],
                 "unknown" => [ "État inconnu (sonde muette)", "Unknown (probe silent)" ],
                 "met" => [ "objectif tenu", "target met" ], "missed" => [ "objectif manqué", "target missed" ],
                 "insufficient_data" => [ "mesure insuffisante", "insufficient data" ] }.freeze

      TEMPLATE = <<~HTML
        <!doctype html>
        <html lang="fr">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>Arc Seuil Cloud — état du service</title>
          <style>
            :root { color-scheme: light dark; --ok: #1b6e2d; --ko: #a4262c; --muted: #4a525c; }
            body { font: 16px/1.5 system-ui, sans-serif; max-width: 46rem; margin: 2rem auto; padding: 0 1rem; }
            .state { padding: 1rem; border-radius: .5rem; color: #fff; background: var(--muted); }
            .state.operational { background: var(--ok); } .state.outage { background: var(--ko); }
            table { width: 100%; border-collapse: collapse; } td, th { padding: .4rem; border-bottom: 1px solid #ccc; text-align: left; }
          </style>
        </head>
        <body>
          <main>
          <h1>Arc Seuil Cloud</h1>
          <p class="state <%= current %>" data-state="<%= current %>"><strong><%= h label(current) %></strong></p>
          <h2>Disponibilité en heures ouvrées · Availability (business hours)</h2>
          <table>
            <tr><th>Mois · Month</th><th>%</th><th>Objectif · Target</th><th>Verdict</th></tr>
            <%- months.each do |m| -%>
            <tr data-month="<%= h m[:month] %>"><td><%= h m[:month] %></td><td><%= m[:availability_percent] ? format("%.3f", m[:availability_percent]) : "—" %></td><td><%= m[:target_percent] %> %</td><td><%= h label(m[:status]) %></td></tr>
            <%- end -%>
          </table>
          <h2>Incidents du mois · This month's incidents</h2>
          <%- incidents = months.first[:incidents] -%>
          <%- if incidents.empty? -%>
          <p>Aucun · None</p>
          <%- else -%>
          <ul>
            <%- incidents.each do |i| -%>
            <li><%= h local(Time.iso8601(i[:from])) %> → <%= h local(Time.iso8601(i[:to])) %> (<%= i[:minutes] %> min)</li>
            <%- end -%>
          </ul>
          <%- end -%>
          <h2>Maintenances annoncées · Scheduled maintenance</h2>
          <%- if upcoming.empty? -%>
          <p>Aucune · None</p>
          <%- else -%>
          <ul>
            <%- upcoming.each do |m| -%>
            <li><%= h local(m.from) %> → <%= h local(m.to) %></li>
            <%- end -%>
          </ul>
          <%- end -%>
          <%- if @rejected.positive? -%>
          <p data-rejected="<%= @rejected %>">Lignes de mesure illisibles · Unreadable probe lines : <%= @rejected %> (comptées indisponibles si datées · counted as down when dated)</p>
          <%- end -%>
          <p>Mesure externe chaque minute ; mise à jour <%= h local(@now) %> (<%= h @zone.name %>).</p>
          </main>
        </body>
        </html>
      HTML

      def initialize(samples:, maintenances: [], rejected: 0, now: Time.current, config: Availability.config)
        @samples = samples.sort_by { |s| [ s.at, s.ok ? 0 : 1 ] } # à heure égale, un échec passe en dernier : « Incident »
        @maintenances = maintenances
        @rejected = rejected
        @now = now
        @calculator = Availability.new(samples: samples, maintenances: maintenances, rejected: rejected, config: config)
        @zone = ActiveSupport::TimeZone[config.fetch(:time_zone)]
      end

      def current
        last = @samples.last
        return "unknown" if last.nil? || last.at < @now - FRESH

        last.ok ? "operational" : "outage"
      end

      def months
        @months ||= begin
          today = @now.in_time_zone(@zone).to_date
          [ today, today.prev_month, today.prev_month(2) ].map { |d| @calculator.report(d.strftime("%Y-%m")) }
        end
      end

      def upcoming
        @maintenances.select { |m| m.to > @now }.sort_by(&:from)
      end

      def render
        ERB.new(TEMPLATE, trim_mode: "-").result(binding)
      end

      private

      def label(key) = LABELS.fetch(key).join(" · ")

      def local(time) = time.in_time_zone(@zone).strftime("%d.%m.%Y %H:%M")

      def h(text) = ERB::Util.html_escape(text)
    end
  end
end
