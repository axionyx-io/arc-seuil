# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-08 (modifier une visite ; le visiteur reçoit la mise à jour par e-mail), VIS-16 (approbation),
# KIO-03 (QR d'arrivée), NOT-04. Constat d'Axionyx, cadré par Axionyx le 28/11 20h06 : une visite d'un type soumis à
# approbation, approuvée et invitée, déplacée 09:30 → 11:00 repassait « à approuver » sans RIEN dire au visiteur (il gardait
# son invitation de 09:30), puis recevait à la ré-approbation une invitation NEUVE qui ne disait pas que la visite avait
# changé. Attendu :
#   1. dès la modification d'une visite déjà annoncée qui repasse en attente : e-mail « Visite modifiée » qui dit que l'heure
#      annoncée ne vaut plus et qu'une confirmation suit (sans QR ni agenda) ;
#   2. à la ré-approbation : e-mail « Visite modifiée » (gabarit de VIS-08, .ics même UID, SEQUENCE+1), pas une invitation ;
#      une visite jamais annoncée reçoit l'invitation normale ;
#   3. l'ancien QR ne permet plus d'arriver, ni pendant l'attente ni après (signature liée au créneau annoncé).
RSpec.describe "Visite annoncée, modifiée, à ré-approuver (VIS-08, VIS-16)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults!.first.tap { |t| t.update!(requires_approval: true) } } }
  let(:day) { 3.days.from_now.in_time_zone("Europe/Zurich").to_date }

  before do
    map_groups!(acme)
    %w[b.keller d.favre].each { |login| sign_in(login) && delete("/app/session") }
  end

  after { SolidQueue::Job.where(class_name: "NotificationDeliveryJob").delete_all }

  def emails(template) = with_tenant(acme) { Notification.where(template: template).pluck(:recipient) }

  def as(login)
    sign_in(login)
    yield
  ensure
    delete "/app/session"
  end

  def book!
    as("d.favre") do
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: "#{day.iso8601} 09:30" },
                                    visitors: [ { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } ] }, as: :json
    end
    with_tenant(acme) { Visit.order(:id).last }
  end

  def approve!(visit) = as("b.keller") { post "/app/approvals/#{visit.public_id}/approve", as: :json }

  def move!(visit, time) = as("d.favre") { patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: "#{day.iso8601} #{time}" } }, as: :json }

  # E-mails au visiteur remis par la file (NotificationDeliveryJob exécuté), le dernier d'abord.
  def delivered_to_visitor
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).order(:id).each do |job|
      job.update!(finished_at: Time.current)
      ActiveJob::Base.execute(job.arguments)
    end
    ActionMailer::Base.deliveries.select { |m| m.to == [ "marie@radium.example" ] }.reverse
  end

  def kiosk_lookup(token)
    post "/kiosk/arrivals/lookup", params: { tenant: acme.public_id, token: token }
    response.status
  end

  # Visite approuvée et invitée (09:30), ancien QR relevé, puis déplacée à 11:00 : elle repasse en attente.
  def announced_then_moved!
    visit = book!
    approve!(visit)
    expect(emails("visitor_mailer.invitation")).to eq([ "marie@radium.example" ])
    old_qr = with_tenant(acme) { QrToken.arrival(visit.visit_visitors.sole, origin: "invitation") }
    sequence = with_tenant(acme) { visit.reload.calendar_sequence }
    move!(visit, "11:00")
    expect(with_tenant(acme) { visit.reload.status }).to eq("pending_approval")
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    [ visit, old_qr, sequence ]
  end

  it "1. dès la modification : « Visite modifiée », l'heure annoncée ne vaut plus, confirmation à suivre ; ancien QR refusé pendant l'attente" do
    _visit, old_qr, = announced_then_moved!
    expect(emails("visitor_mailer.pending_change")).to eq([ "marie@radium.example" ])
    mail = delivered_to_visitor.first
    expect(mail.subject).to start_with("Visite modifiée chez Acme SA")
    expect(mail.text_part.decoded).to include("n'est plus valable", "confirmation", "11h00")
    expect(mail.attachments.map(&:filename)).to be_empty # ni QR ni agenda tant que la visite n'est pas confirmée
    expect(kiosk_lookup(old_qr)).to eq(404)
  end

  # Ajout d'Axionyx (28/11 21h05) : le premier e-mail cite l'ANCIENNE heure en clair à côté de la nouvelle, dans la langue
  # du visiteur, dans le fuseau du SITE, sans zéro initial au jour.
  it "1 bis. l'avis « à confirmer » cite l'ancienne heure et la nouvelle (FR/DE/EN, fuseau du site, jour sans zéro)" do
    vv = with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: Time.find_zone("Europe/Zurich").local(2026, 12, 2, 11, 0))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
    end
    previous = Time.find_zone("Europe/Zurich").local(2026, 12, 2, 9, 30).utc.iso8601
    expected = { "fr" => [ "prévue le 2 décembre à 09h30", "nouvelle proposition\u00A0: 2 décembre à 11h00" ],
                 "de" => [ "geplant am 2. Dezember um 09:30", "neuer Vorschlag: 2. Dezember um 11:00" ],
                 "en" => [ "planned for 2 December at 09:30", "new proposal: 2 December at 11:00" ] }
    expected.each do |locale, phrases|
      mail = with_tenant(acme) { I18n.with_locale(locale) { VisitorMailer.with(visit_visitor: vv, previous_at: previous).pending_change.message } }
      expect([ mail.text_part.decoded, mail.html_part.decoded ]).to all(include(*phrases)), locale
    end
  end

  it "2. à la ré-approbation : « Visite modifiée » (.ics même UID, SEQUENCE+1), pas une invitation neuve" do
    visit, _old_qr, sequence = announced_then_moved!
    approve!(visit)
    expect([ emails("visitor_mailer.invitation").size, emails("visitor_mailer.updated") ]).to eq([ 1, [ "marie@radium.example" ] ])
    updated = delivered_to_visitor.first
    ics = MeetingMime.calendar(updated).decoded
    expect([ ics.include?("UID:#{visit.public_id}@arc-seuil"), ics[/SEQUENCE:(\d+)/, 1].to_i ]).to eq([ true, sequence + 1 ])
    expect(updated.text_part.decoded).to include("a été modifiée", "11h00")
  end

  it "3. après la ré-approbation : l'ancien QR (créneau de 09:30) est refusé, celui de l'e-mail « modifiée » accepté" do
    visit, old_qr, = announced_then_moved!
    expect(kiosk_lookup(old_qr)).to eq(404)
    approve!(visit)
    expect(kiosk_lookup(old_qr)).to eq(404)
    reasons = with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").map { |e| e.after_data["reason"] } }
    expect(reasons).to eq(%w[superseded superseded]) # créneau changé : refusé avant même la règle « à approuver »
    expect(kiosk_lookup(with_tenant(acme) { QrToken.arrival(visit.visit_visitors.sole, origin: "invitation") })).to eq(200)
  end

  it "jamais annoncée (en attente dès la création) : rien au visiteur à la modification, l'invitation normale à l'approbation" do
    visit = book!
    move!(visit, "11:00")
    expect(emails("visitor_mailer.pending_change")).to be_empty
    approve!(visit)
    expect(emails("visitor_mailer.invitation")).to eq([ "marie@radium.example" ])
    expect(emails("visitor_mailer.updated")).to be_empty
  end

  it "gabarit « modifiée, à confirmer » en FR, DE et EN" do
    %w[fr de en].each do |locale|
      I18n.with_locale(locale) do
        %w[subject body pending].each { |key| expect(I18n.t("visitor_mailer.pending_change.#{key}", default: nil)).to be_present, "#{locale}.#{key}" }
      end
    end
  end
end
