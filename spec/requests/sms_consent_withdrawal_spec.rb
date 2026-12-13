# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07, VIS-06, VIS-14, RGPD-03, V2-9, décisions d'Axionyx du 02/12 21h33 et 21h03
# (contrôle du code du lot B : SMS-B1, SMS-M1, SMS-M2, SMS-M3, m-a, m-b, m-c).
# - Série : l'accord n'est jamais recopié dans les occurrences ; un retrait arrête tout SMS, occurrences comprises ;
# - lien : « Ne plus recevoir de SMS » retire aussi l'accord durable donné à la tablette, journalisé ;
# - borne : jamais de retrait sans geste (paramètre absent = rien ne change ; « false » explicite = retrait journalisé) ;
# - arrivée pré-annoncée : le serveur dit si la case est proposée et déjà acceptée (jamais le numéro) et applique le choix ;
# - droit d'accès complet ; refus par le lien = plus de SMS Wi-Fi ; numéro saisi à la borne = numéro de l'accord.
RSpec.describe "Retrait de l'accord SMS, partout et lu à l'envoi (décision 21h03)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) do
    with_tenant(acme) do
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
      VisitorType.install_defaults!.find { |t| t.key == "visitor" }.tap do |type|
        type.update!(send_wifi: true)
        type.form_fields.find_by!(key: "phone").update!(requirement: "optional")
      end
    end
  end
  let(:marie) do
    with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "+41791234567", sms_consent_at: 1.day.ago) }
  end

  before { map_groups!(acme) }

  def run_jobs
    3.times do
      SolidQueue::Job.where(finished_at: nil).where.not(class_name: "VisitReminderJob").order(:id).each do |job|
        ActiveJob::Base.execute(job.arguments)
        job.update!(finished_at: Time.current)
      end
    end
  end

  def visit_for(visitor, at:, **attrs)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: at, host_user: User.find_by(login: "d.favre") || create(:user), **attrs)
      create(:visit_visitor, visit: visit, visitor: visitor)
    end
  end

  def reminder_sms_on_eve_of(participation)
    participation = with_tenant(acme) { VisitVisitor.includes(:visit).find(participation.id) }
    eve = (participation.visit.scheduled_at.in_time_zone(zone).to_date - 1).in_time_zone(zone).change(hour: 18)
    travel_to(eve) do
      with_tenant(acme) { VisitReminder.run!(now: eve) }
      run_jobs
    end
    Seuil::Adapters::Sms::Fake.deliveries.select { |sms| sms[:body].start_with?("Rappel") }
  end

  it "série : accord jamais recopié dans les occurrences, et le retrait sur la fiche arrête les SMS de toute la série" do
    rule, = VisitRecurrence.parse({ freq: "weekly", until: 5.weeks.from_now.to_date.iso8601 }, 1.week.from_now.change(hour: 9))
    root = visit_for(marie, at: 1.week.from_now.change(hour: 9), recurrence: rule)
    with_tenant(acme) do
      root.update!(sms_opt_in: true) # accord par le lien de la 1re date
      VisitRecurrence.extend!(root.visit)
    end
    occurrences = with_tenant(acme) { VisitRecurrence.series(root.visit).order(:scheduled_at).map { |v| v.visit_visitors.sole } }
    expect(occurrences.drop(1).map(&:sms_opt_in)).to all(be(false)) # jamais recopié
    expect(reminder_sms_on_eve_of(occurrences[1]).size).to eq(1) # accord durable lu à l'envoi
    sign_in("a.martin")
    delete "/app/visitors/#{marie.public_id}/sms_consent", as: :json
    expect(response).to have_http_status(:ok)
    Seuil::Adapters::Sms::Fake.reset!
    expect(reminder_sms_on_eve_of(occurrences[2])).to eq([])
    expect(with_tenant(acme) { root.reload.sms_opt_in }).to be(false) # l'accord du lien sur la série est retiré aussi
  end

  it "lien : « Ne plus recevoir de SMS » retire l'accord durable donné à la tablette, journalisé" do
    participation = visit_for(marie, at: 3.days.from_now.change(hour: 10))
    token = with_tenant(acme) { VisitLink.issue!(visit: participation.visit, visitor: marie, purpose: "sms", uses: 10).last }
    get "/visit/#{token}"
    context = JSON.parse(Nokogiri::HTML5(response.body).at_css("#visit")["data-context"])
    expect(context["sms"]).to include("opted_in" => true, "durable" => true)
    expect(response.body).not_to include("791234567")
    post "/visit/#{token}/sms", params: { consent: false }, as: :json
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { marie.reload.sms_consent_at }).to be_nil
    expect(reminder_sms_on_eve_of(participation)).to eq([])
    expect(with_tenant(acme) { AuditEvent.where(action: "visit.sms_consent").map(&:after_data) }).to include({ "consent" => false, "via" => "link" })
  end

  describe "à la borne" do
    before { post "/kiosk/activate", params: { code: kiosk.issue_activation_code! } }

    def walk_in(**sms)
      with_tenant(acme) { CheckIn.where(left_at: nil).update_all(left_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
      post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                         answers: { first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "079 123 45 67" } }.merge(sms)
      expect(response).to have_http_status(:created)
      run_jobs
    end

    it "sans rendez-vous : case non touchée (paramètre absent), l'accord est gardé ; décochée explicitement, retiré et journalisé" do
      marie
      walk_in
      expect(with_tenant(acme) { marie.reload.sms_consent_at }).to be_present
      walk_in(sms_reminders: "false")
      expect(with_tenant(acme) { marie.reload.sms_consent_at }).to be_nil
      expect(with_tenant(acme) { AuditEvent.where(action: "visit.sms_consent").map(&:after_data) }).to eq([ { "consent" => false, "via" => "kiosk" } ])
    end

    it "pré-annoncée : la recherche dit « proposée » et « déjà acceptée » (jamais le numéro) ; le choix est appliqué à l'arrivée" do
      participation = visit_for(marie, at: 1.hour.from_now)
      token = with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") }
      post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: token } # « Est-ce bien vous ? » (lot A)
      expect(response.parsed_body["sms"]).to eq("reminders_offered" => true, "reminders_consented" => true)
      expect(response.body).not_to include("791234567")
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token, sms_reminders: "false" }
      expect(response).to have_http_status(:created)
      expect(with_tenant(acme) { marie.reload.sms_consent_at }).to be_nil
      later = visit_for(marie, at: 2.days.from_now)
      expect(reminder_sms_on_eve_of(later)).to eq([])
    end

    # Décision 22h16 (SMS-B2) : le numéro saisi reste sur la VISITE et ne modifie jamais la fiche ; pas d'accord durable.
    it "numéro saisi à la borne différent de celui du contact : le SMS Wi-Fi de la visite part au numéro saisi, la fiche est intacte (m-c)" do
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
      with_tenant(acme) do
        st = site.site_tenant_for(acme)
        st.update!(settings: st.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Invites",
                   wifi_passphrase: "Phrase-du-Jour-26", wifi_passphrase_updated_at: Time.current)
        marie.update!(sms_consent_at: nil, phone: "+41790000000")
      end
      walk_in(sms_consent: "true", sms_reminders: "true")
      expect(Seuil::Adapters::Sms::Fake.deliveries.map { |sms| sms[:to] }).to eq([ "+41791234567" ])
      expect(with_tenant(acme) { marie.reload.then { |m| [ m.phone, m.sms_consent_at ] } }).to eq([ "+41790000000", nil ])
    end
  end

  it "droit d'accès : date de l'accord durable et accord Wi-Fi exportés (m-a) ; refus par le lien : plus de SMS Wi-Fi (m-b)" do
    participation = visit_for(marie, at: 3.days.from_now)
    with_tenant(acme) { participation.update!(sms_wifi_consent: true) }
    export = with_tenant(acme) { DataSubject.new(marie).export }
    expect(export[:sms_reminders_consent_at]).to be_present
    expect(export[:visits].sole[:sms]).to include(wifi_consent: true)
    token = with_tenant(acme) { VisitLink.issue!(visit: participation.visit, visitor: marie, purpose: "sms", uses: 10).last }
    post "/visit/#{token}/sms", params: { consent: false }, as: :json
    expect(with_tenant(acme) { participation.reload.sms_wifi_consent? }).to be(false)
  end
end
