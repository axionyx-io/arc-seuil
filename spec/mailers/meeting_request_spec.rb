# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-03, VIS-08, INT-07, NOT-02, V2-6 (Axionyx 02/12 : « plutôt que ce soit un email avec une
# invitation de rendez-vous, il faut que ce soit directement un rendez-vous […] toutes les informations qu'on a dedans »),
# décision G3 d'Axionyx (le QR reste DANS l'élément d'agenda).
# Le message reçu est une demande de réunion : multipart/mixed > multipart/alternative > text/plain, HTML (avec le QR en
# cid:) et text/calendar; method=REQUEST EN LIGNE ; aucun .ics en pièce jointe. Le message est relu sous sa forme MIME
# ENCODÉE (ce que reçoivent le relais SMTP et Graph sendMail), puis la modification (même UID, SEQUENCE+1) et
# l'annulation (CANCEL), y compris par le visiteur lui-même. La preuve dans un VRAI Outlook (boutons Accepter / Refuser,
# QR visible dans l'élément) n'est PAS donnée ici : elle attend la boîte de test d'Axionyx.
RSpec.describe "Invitation = vrai rendez-vous (V2-6)", :roles, type: :request do
  let(:acme) { create(:tenant, :acme) }
  let(:site) do
    create(:site, name: "Acme — siège", address: "Rue de l'Industrie 12, 1400 Yverdon", tenants: [ acme ]).tap do |s|
      s.access_plan.attach(io: StringIO.new("%PDF-1.4 accès"), filename: "acces.pdf", content_type: "application/pdf")
    end
  end
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |type| type.key == "visitor" } } }
  let(:visit) do
    with_tenant(acme) do
      create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 3.days.from_now.change(hour: 9, min: 30), duration_min: 90,
                     host_user: create(:user, name: "David Favre"), purpose: "Négociation confidentielle")
    end
  end
  let(:participation) do
    with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example")) }
  end

  # Le message tel qu'il part : encodé puis relu.
  def sent(action, **params)
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: participation, **params).public_send(action).message }
    Mail.new(mail.encoded)
  end

  def deliver_all
    ActionMailer::Base.deliveries.clear
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).find_each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
    ActionMailer::Base.deliveries.dup
  end

  def unfolded(part) = part.decoded.gsub(/\r\n[ \t]/, "")

  def calendar_of(mail) = mail.all_parts.find { |part| part.mime_type == "text/calendar" }

  it "compose une demande de réunion : alternative texte / HTML+QR / text/calendar REQUEST en ligne, plans en pièces jointes" do
    mail = sent(:invitation)
    expect(mail.mime_type).to eq("multipart/mixed")
    alternative = mail.parts.first
    expect(alternative.mime_type).to eq("multipart/alternative")
    expect(alternative.parts.map(&:mime_type)).to eq(%w[text/plain multipart/related text/calendar])
    calendar = alternative.parts.last
    expect(calendar.content_type).to include("method=REQUEST").and include("charset=UTF-8")
    expect([ calendar.attachment?, calendar.header["Content-Disposition"] ]).to eq([ false, nil ]) # en ligne, jamais joint
    related = alternative.parts[1]
    expect(related.parts.map(&:mime_type)).to eq(%w[text/html image/png])
    qr = related.parts.last
    expect([ qr.inline?, related.parts.first.decoded.include?("cid:#{qr.cid}") ]).to eq([ true, true ])
    # Pièces jointes : les plans et les règlements à lire, jamais un fichier .ics.
    expect([ mail.attachments.map(&:filename).grep(/\.ics\z/), mail.parts.drop(1).map(&:filename).include?("plan-acces.pdf") ]).to eq([ [], true ])
  end

  it "met dans l'événement toutes les informations de l'e-mail : date, durée, lieu, hôte, liens, QR (ATTACH), ORGANIZER et ATTENDEE" do
    mail = sent(:invitation)
    ics = unfolded(calendar_of(mail))
    expect(ics).to include("METHOD:REQUEST", "UID:#{visit.public_id}@arc-seuil", "SEQUENCE:0", "ATTENDEE", "mailto:marie@radium.example",
                           "LOCATION:Acme — siège\\, Rue de l'Industrie 12\\, 1400 Yverdon")
    expect(ics).to match(/^ORGANIZER;CN="?David Favre"?:mailto:/)
    event = Icalendar::Calendar.parse(calendar_of(mail).decoded).first.events.first
    description = event.description.to_s
    expect(description).to include("David Favre", "Rue de l'Industrie 12, 1400 Yverdon", "Durée prévue\u00a0: 1 h 30",
                                   I18n.with_locale(:fr) { I18n.l(visit.scheduled_at.in_time_zone(site.zone).to_date, format: "%-d %B %Y") })
    expect(description).to include("/visit/") # liens autorisés (annulation…) : installation externe par défaut
    expect(description).not_to include("Négociation confidentielle") # NOT-04 : le motif n'est pas dans l'e-mail
    expect(event.custom_property("x_alt_desc").first.to_s).to include("David Favre")
    attach = event.attach.sole
    expect(attach.ical_params["fmttype"]).to eq([ "image/png" ])
    expect(Base64.strict_decode64(attach.value)).to eq(mail.attachments.find(&:inline?).decoded) # le QR de l'e-mail, à l'octet près
  end

  it "déplace le MÊME rendez-vous à la modification (même UID, SEQUENCE+1), puis l'annule (CANCEL), sans pièce jointe .ics" do
    with_tenant(acme) { visit.update!(calendar_sequence: 1, scheduled_at: visit.scheduled_at + 1.day) }
    updated = sent(:updated)
    calendar = calendar_of(updated)
    expect(calendar.content_type).to include("method=REQUEST")
    expect(unfolded(calendar)).to include("UID:#{visit.public_id}@arc-seuil", "SEQUENCE:1", "ATTACH;")
    expect(updated.parts.first.mime_type).to eq("multipart/alternative")

    with_tenant(acme) { visit.update!(status: "cancelled", cancelled_at: Time.current, calendar_sequence: 2) }
    cancelled = sent(:cancelled)
    calendar = calendar_of(cancelled)
    expect(calendar.content_type).to include("method=CANCEL")
    expect(unfolded(calendar)).to include("METHOD:CANCEL", "STATUS:CANCELLED", "UID:#{visit.public_id}@arc-seuil", "SEQUENCE:2")
    expect(unfolded(calendar)).not_to include("ATTACH") # aucun QR pour un rendez-vous annulé
    expect(cancelled.attachments).to be_empty
  end

  it "envoie au visiteur qui annule par son lien un CANCEL de son rendez-vous (même UID, SEQUENCE+1)" do
    token = with_tenant(acme) { VisitLink.issue!(visit: participation.visit, visitor: participation.visitor, purpose: "cancel") }.last
    post "/visit/#{token}/cancellation"
    expect(response).to have_http_status(:created)
    mails = deliver_all
    to_visitor = mails.find { |m| m.to == [ "marie@radium.example" ] }
    expect(to_visitor).to be_present
    calendar = calendar_of(Mail.new(to_visitor.encoded))
    expect(calendar.content_type).to include("method=CANCEL")
    expect(unfolded(calendar)).to include("UID:#{visit.public_id}@arc-seuil", "SEQUENCE:1", "STATUS:CANCELLED")
  end

  it "garde la partie calendrier en ligne par Microsoft 365 (MIME brut de Graph sendMail), même allégé au-delà de 4 Mo" do
    config = { tenant_id: "contoso", client_id: "app", client_secret: "s", mailbox: "accueil@acme.example", timeout: 2 }
    stub_request(:post, %r{login\.microsoftonline\.com}).to_return(status: 200, body: { access_token: "t" }.to_json)
    send_url = "https://graph.microsoft.com/v1.0/users/accueil%40acme.example/sendMail"
    stub_request(:post, send_url).to_return(status: 202)
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: participation).invitation.message }
    mail.attachments["lourd.pdf"] = { mime_type: "application/pdf", content: Random.bytes(3_500_000) }
    Seuil::Adapters::Messaging::Microsoft365.new(config: config).deliver(mail)
    expect(a_request(:post, send_url).with { |req|
      graph = Mail.new(Base64.strict_decode64(req.body))
      calendar = calendar_of(graph)
      calendar && calendar.content_type.include?("method=REQUEST") && !calendar.attachment? &&
        graph.attachments.none? { |a| a.filename == "lourd.pdf" } && graph.attachments.any?(&:inline?)
    }).to have_been_made
  end
end
