# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07, NOT-03, VIS-14, URG-07, RGPD-03, V2-9, décision d'Axionyx du 02/12 21h33
# (contrôle du code du lot B : BLOQUANT « accord durable sur une case Wi-Fi », MAJEUR « accord recopié dans les visites »).
# L'accord SMS est PAR USAGE :
# - la case « Recevoir l'accès Wi-Fi par SMS » ne vaut que pour le SMS Wi-Fi de CETTE visite ;
# - l'accord durable (rappels des visites suivantes) exige sa propre case, qui le dit ;
# - l'accord est lu AU MOMENT DE L'ENVOI (jamais recopié dans les visites créées) : retiré, plus aucun SMS, même pour une
#   visite créée avant le retrait ;
# - retrait possible partout (lien, borne, fiche contact par l'accueil), journalisé.
RSpec.describe "Accord SMS par usage, lu à l'envoi (décision 21h33)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:visitor_type) do
    with_tenant(acme) do
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
      VisitorType.install_defaults!.find { |t| t.key == "visitor" }.tap do |type|
        type.update!(send_wifi: true)
        type.form_fields.find_by!(key: "phone").update!(requirement: "optional")
      end
    end
  end
  # Accord durable donné à la tablette par un contact RECONNU dont la fiche porte un numéro saisi au back-office (décision
  # 22h51) : arrivée pré-annoncée (QR), case des rappels cochée.
  let(:known_marie) do
    with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "+41791234567") }
  end

  before do
    map_groups!(acme)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    with_tenant(acme) do
      st = site.site_tenant_for(acme)
      st.update!(settings: st.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Invites",
                 wifi_passphrase: "Phrase-du-Jour-26", wifi_passphrase_updated_at: Time.current)
    end
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def run_jobs
    3.times do
      SolidQueue::Job.where(finished_at: nil).where.not(class_name: "VisitReminderJob").order(:id).each do |job|
        ActiveJob::Base.execute(job.arguments)
        job.update!(finished_at: Time.current)
      end
    end
  end

  # Arrivée sans rendez-vous à la borne, avec les cases cochées ou non.
  def walk_in(wifi:, reminders: nil)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "079 123 45 67" },
                                       sms_consent: wifi.to_s, sms_reminders: reminders.nil? ? nil : reminders.to_s }.compact
    expect(response).to have_http_status(:created)
    run_jobs
    with_tenant(acme) { VisitVisitor.order(:id).last.visitor }
  end


  def announced_with_reminders(value = "true")
    marie = known_marie
    participation = with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 30.minutes.from_now)
      create(:visit_visitor, visit: visit, visitor: marie)
    end
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") }, sms_reminders: value }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { marie.reload }
  end

  def later_visit(visitor)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 3.days.from_now.change(hour: 10))
      create(:visit_visitor, visit: visit, visitor: visitor)
    end
  end

  def reminder_sms_for(participation)
    participation = with_tenant(acme) { VisitVisitor.includes(:visit).find(participation.id) }
    eve = (participation.visit.scheduled_at.in_time_zone(zone).to_date - 1).in_time_zone(zone).change(hour: 18)
    travel_to(eve) do
      with_tenant(acme) { VisitReminder.run!(now: eve) }
      run_jobs
    end
    Seuil::Adapters::Sms::Fake.deliveries.select { |sms| sms[:body].start_with?("Rappel") }
  end

  it "case Wi-Fi seule : le SMS Wi-Fi de cette visite part, AUCUN rappel par SMS pour une visite suivante" do
    marie = walk_in(wifi: true)
    expect(Seuil::Adapters::Sms::Fake.deliveries.map { |sms| sms[:body] }).to contain_exactly(include("Acme-Invites"))
    expect(marie.sms_consent_at).to be_nil
    later = later_visit(marie)
    expect(later.reload.sms_opt_in).to be(false) # rien de recopié
    expect(reminder_sms_for(later)).to eq([])
  end

  it "case « rappels de mes prochaines visites » (contact reconnu, numéro de la fiche) : le rappel de la visite suivante part par SMS" do
    marie = announced_with_reminders
    expect(marie.sms_consent_at).to be_present
    later = later_visit(marie)
    expect(later.reload.sms_opt_in).to be(false) # lu à l'envoi, jamais recopié
    expect(reminder_sms_for(later).map { |sms| sms[:to] }).to eq([ "+41791234567" ])
  end

  it "accord retiré par l'accueil sur la fiche contact : la visite DÉJÀ créée ne reçoit plus de SMS ; retrait journalisé" do
    marie = announced_with_reminders
    later = later_visit(marie)
    sign_in("a.martin")
    delete "/app/visitors/#{marie.public_id}/sms_consent", as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["visitor"]).to include("sms_consent_at" => nil)
    expect(reminder_sms_for(later)).to eq([])
    event = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "visit.sms_consent" && e.after_data["via"] == "back_office" }
    expect(event.after_data).to eq("consent" => false, "via" => "back_office")
  end

  it "accord retiré à la borne (case des rappels décochée) : plus de SMS de rappel, retrait journalisé" do
    marie = announced_with_reminders
    later = later_visit(marie)
    with_tenant(acme) { CheckIn.where(left_at: nil).update_all(left_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
    announced_with_reminders("false") # case pré-cochée décochée par la personne
    expect(marie.reload.sms_consent_at).to be_nil
    expect(reminder_sms_for(later)).to eq([])
    with_tenant(acme) do
      expect(AuditEvent.where(action: "visit.sms_consent").map(&:after_data)).to include({ "consent" => false, "via" => "kiosk" })
    end
  end
end
