# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : visites (VIS-01, VIS-02, VIS-09)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:globex_site) { create(:site, tenants: [ globex ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:marie) { { first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example" } }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  def book(host: nil, visitors: [ marie ], **visit)
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-02 10:30",
                                           duration_min: 90, purpose: "Audit qualité", host: host }.merge(visit), visitors: visitors }
  end

  it "laisse la réception pré-enregistrer pour un collègue, à l'heure du site, avec plusieurs visiteurs" do
    sign_in("a.martin")
    get "/app/visits/new"
    expect(response.parsed_body).to include("host_choice" => true)
    get "/app/hosts", params: { q: "fav" }
    expect(response.parsed_body["hosts"].map { |h| h["login"] }).to eq([ "d.favre" ])
    book(host: "d.favre", visitors: [ marie, { first_name: "Pierre", last_name: "Curie" } ])
    expect(response).to have_http_status(:created)
    visit = with_tenant(acme) { Visit.find_by!(public_id: response.parsed_body.dig("visit", "public_id")) }
    expect(visit.scheduled_at).to eq(Time.utc(2026, 11, 2, 9, 30)) # 10:30 à Zurich (heure d'hiver)
    expect(visit).to have_attributes(host_user: User.find_by!(login: "d.favre"), created_by: User.find_by!(login: "a.martin"),
                                     status: "expected", duration_min: 90, purpose: "Audit qualité", participants_count: 2)
    with_tenant(acme) do
      expect(visit.visitors.map(&:owner_user_id)).to eq([ nil, nil ]) # carnet partagé (réception)
      expect(AuditEvent.where(action: "visit.created").sole.after_data).to include("visitors" => 2, "for_self" => false)
    end
  end

  it "impose à l'hôte d'être l'hôte de sa visite (VIS-02) et range ses visiteurs dans son carnet privé" do
    sign_in("d.favre")
    get "/app/visits/new"
    expect(response.parsed_body).to include("host_choice" => false)
    book(host: "a.martin")
    expect(response.parsed_body["fields"]).to eq("host" => "valeur non valable")
    get "/app/hosts", params: { q: "mar" }
    expect(response).to have_http_status(:forbidden)
    book
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      visit = Visit.sole
      expect([ visit.host_user.login, visit.visitors.sole.owner_user.login ]).to eq(%w[d.favre d.favre])
    end
  end

  it "refuse un site ou un type de Globex, une date illisible, une visite sans visiteur ; la sécurité ne crée rien" do
    sign_in("a.martin")
    book(site: globex_site.public_id)
    expect(response.parsed_body["fields"]).to include("site")
    book(scheduled_at: "demain matin")
    expect(response.parsed_body["fields"]).to include("scheduled_at")
    book(visitors: [])
    expect(response.parsed_body["fields"]).to include("visitors")
    delete "/app/session"
    sign_in("c.rossi")
    book
    expect(response).to have_http_status(:forbidden)
    with_tenant(acme) { expect(Visit.count).to eq(0) }
  end

  describe "VIS-09 : mes visites et registre" do
    let(:favre) { User.find_by!(login: "d.favre") }

    before do
      sign_in("d.favre")
      # Deux réservations à venir, datées par rapport au jour du test (dates fixes du 02 et du 03/11 devenues passées).
      upcoming = Time.find_zone("Europe/Zurich").today + 7
      book(scheduled_at: "#{upcoming.iso8601} 10:30")
      book(scheduled_at: "#{(upcoming + 1).iso8601} 09:00")
      with_tenant(acme) do
        create(:visit, site: site, host_user: create(:user, login: "autre.hote"), scheduled_at: 2.days.from_now)
        create(:visit, site: site, host_user: favre, status: "arrived", scheduled_at: Time.current)
        create(:visit, site: site, host_user: favre, status: "left", scheduled_at: 3.days.ago)
        create(:visit, site: site, host_user: favre, status: "expected", scheduled_at: 2.days.ago) # jamais venue
      end
    end

    it "classe les visites de l'hôte en à venir, en cours et passées, sans celles des autres" do
      counts = %w[upcoming current past].map do |tab|
        get "/app/visits", params: { tab: tab }
        response.parsed_body["visits"].size
      end
      expect(counts).to eq([ 2, 1, 2 ]) # les deux réservées dans une semaine ; l'arrivée du jour ; la partie et l'absente
      get "/app/visits", params: { tab: "upcoming" }
      expect(response.parsed_body["visits"].map { |v| v["host"] }.uniq).to eq([ favre.name ])
    end

    it "montre tout le registre à la réception, 20 par page, et rien de Globex" do
      delete "/app/session"
      sign_in("a.martin")
      with_tenant(acme) { 21.times { create(:visit, site: site, scheduled_at: 5.days.from_now) } }
      get "/app/visits", params: { tab: "upcoming" }
      expect(response.parsed_body).to include("page" => 1, "more" => true)
      expect(response.parsed_body["visits"].size).to eq(20)
      get "/app/visits", params: { tab: "upcoming", page: 2 }
      expect(response.parsed_body["visits"].size).to be >= 3
      globex_visit = with_tenant(globex) { create(:visit, site: globex_site) }
      get "/app/visits/#{globex_visit.public_id}"
      expect(response).to have_http_status(:not_found)
    end
  end

  it "crée une série hebdomadaire (VIS-06) et n'invite qu'une fois, .ics avec RRULE" do
    travel_to(Time.zone.parse("2026-10-23 08:00")) do
      sign_in("a.martin") # session ouverte sous l'heure figée (sinon expirée)
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-02 10:30" },
                                    visitors: [ marie ], recurrence: { freq: "weekly", interval: 1, until: "2026-12-21" } }
      expect(response).to have_http_status(:created)
      with_tenant(acme) do
        expect(Visit.count).to eq(8)
        expect(Notification.where(template: "visitor_mailer.invitation").count).to eq(1)
        expect(AuditEvent.find_by!(action: "visit.created").after_data["occurrences"]).to eq(8)
      end
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-02 10:30" },
                                    visitors: [ marie ], recurrence: { freq: "weekly", until: "2028-01-01" } }
      expect(response.parsed_body["fields"]).to include("recurrence_until")
    end
  end

  # G5 du 13/11 (LOW) : la première visite garde la date choisie ; un samedi avec « jours ouvrés seulement » est refusé.
  it "refuse une série quotidienne en jours ouvrés qui commencerait un week-end (VIS-06)" do
    travel_to(Time.zone.parse("2026-10-23 08:00")) do
      sign_in("a.martin")
      daily = { freq: "daily", until: "2026-11-20", weekdays_only: true }
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-07 10:30" },
                                    visitors: [ marie ], recurrence: daily }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]["recurrence"]).to include("week-end")
      expect(with_tenant(acme) { Visit.count }).to eq(0)
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-09 10:30" },
                                    visitors: [ marie ], recurrence: daily }
      expect(response).to have_http_status(:created)
      expect(with_tenant(acme) { Visit.pluck(:scheduled_at).map { |at| at.in_time_zone(site.zone).to_date } }).to all(satisfy { |d| !d.saturday? && !d.sunday? })
    end
  end

  it "rend 422, jamais 500, quand la date manque pour une série en jours ouvrés (G5 du 13/11)" do
    sign_in("a.martin")
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "" },
                                  visitors: [ marie ], recurrence: { freq: "daily", until: 1.week.from_now.to_date.iso8601, weekdays_only: true } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to include("scheduled_at")
    expect(with_tenant(acme) { Visit.count }).to eq(0)
  end

  # Lot après livraison (relecture2 08/12 15h16, démo e33b6b0e) : une visite datée du 05.01.2026 était acceptée
  # « Visite enregistrée » sans rien dire. Elle reste acceptée (trace d'une venue passée), mais le serveur dit qu'elle est
  # datée d'un jour passé, dans le fuseau du SITE, et donne son heure pour que l'écran compare à la sienne.
  it "dit qu'une visite est datée d'un jour passé (fuseau du site), sans la refuser ; heure du serveur au formulaire" do
    sign_in("a.martin")
    travel_to(Time.utc(2026, 12, 9, 8, 0)) do
      get "/app/visits/new"
      expect(response.parsed_body["server_time"]).to eq("2026-12-09T08:00:00.000Z")

      book(scheduled_at: "2026-01-05 10:00")
      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include("scheduled_in_past" => true)

      book(scheduled_at: "2026-12-08 23:30") # veille à Zurich, même si 22:30 UTC
      expect(response.parsed_body).to include("scheduled_in_past" => true)

      book(scheduled_at: "2026-12-09 07:00") # aujourd'hui, heure passée : venue du jour enregistrée après coup, rien à dire
      expect(response.parsed_body).to include("scheduled_in_past" => false)

      book(scheduled_at: "2026-12-10 10:00")
      expect(response.parsed_body).to include("scheduled_in_past" => false)
    end
  end

  # tm-m5 (revue de code ee67665f) : le jour du SITE, pas celui de l'UTC. 23:30 UTC le 08/12 = 00:30 le 09/12 à Zurich :
  # une visite du 08/12 est passée pour le site, alors que l'UTC est encore le 08/12.
  # tm-m3 : une série est jugée sur sa date la PLUS ANCIENNE.
  it "jour passé jugé dans le fuseau du site (00:30 à Zurich) ; série jugée sur sa date la plus ancienne" do
    travel_to(Time.utc(2026, 12, 8, 23, 30)) do
      sign_in("a.martin")
      book(scheduled_at: "2026-12-08 10:00")
      expect(response.parsed_body).to include("scheduled_in_past" => true)
      book(scheduled_at: "2026-12-09 10:00")
      expect(response.parsed_body).to include("scheduled_in_past" => false)

      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-30 10:30" },
                                    visitors: [ marie ], recurrence: { freq: "weekly", interval: 1, until: "2026-12-28" } }
      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include("scheduled_in_past" => true)
    end
  end
end
