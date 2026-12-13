# frozen_string_literal: true

require "rails_helper"
require "csv"

# Exigences couvertes : ADM-10, SECU-06. Contrôle final d'Axionyx du 28/11 (00h52) : le filtre de dates du Journal
# (écran, JSON, export CSV) prenait les jours en UTC ; entre minuit et 01:00 (02:00 l'été) à Zurich, « aujourd'hui » était
# vide et les lignes passaient à la veille. Les bornes sont des jours du FUSEAU DU SITE par défaut de l'entité
# (00:00:00 local → 23:59:59,999 local), converties en UTC pour la requête. Horloge figée : 00:30 en hiver (UTC+1) et
# 01:30 en été (UTC+2), heure de Zurich.
RSpec.describe "Journal : jours du fuseau du site (ADM-10)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Siège", tenants: [ acme ], time_zone: "Europe/Zurich")
    map_groups!(acme)
  end

  def actions(from, to)
    get "/app/audit_events", params: { from: from, to: to, action_name: "settings.changed" }, as: :json
    response.parsed_body["events"].pluck("action")
  end

  def exported(from, to)
    get "/app/audit_events.csv", params: { from: from, to: to }
    CSV.parse(response.body.delete_prefix("﻿"), col_sep: ";").drop(1).map { |row| row[2] }
  end

  { "hiver, 00:30 (UTC+1)" => "2027-01-12 00:30", "été, 01:30 (UTC+2)" => "2027-07-13 01:30" }.each do |season, local|
    it "#{season} : « aujourd'hui » contient la ligne de la nuit, la veille ne la contient pas (écran et export)" do
      now = Time.find_zone("Europe/Zurich").parse(local)
      travel_to(now) do
        with_tenant(acme) { Seuil::Audit.record("settings.changed", actor: "console", subject: acme) }
        sign_in("b.keller")
        today = now.to_date.iso8601
        yesterday = (now.to_date - 1).iso8601
        expect(actions(today, today)).to eq([ "settings.changed" ])
        expect(actions(yesterday, yesterday)).to eq([])
        expect(exported(today, today)).to include("settings.changed")
        expect(exported(yesterday, yesterday)).not_to include("settings.changed")
      end
    end
  end
end
