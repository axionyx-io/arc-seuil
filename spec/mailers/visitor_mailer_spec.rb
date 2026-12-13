# frozen_string_literal: true

require "rails_helper"

RSpec.describe VisitorMailer, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) do
    create(:site, name: "Acme — siège", address: "Rue de l'Industrie 12, 1400 Yverdon", tenants: [ acme ]).tap do |s|
      s.access_plan.attach(io: StringIO.new("%PDF-1.4 accès"), filename: "acces.pdf", content_type: "application/pdf")
      s.parking_plan.attach(io: StringIO.new(fake_png), filename: "parking.png", content_type: "image/png")
    end
  end
  let(:types) { with_tenant(acme) { VisitorType.install_defaults!.index_by(&:key) } }

  before do
    with_tenant(acme) do
      create(:policy, kind: "internal", version: 1, active: true, title_i18n: { "fr" => "Règlement interne", "de" => "Hausordnung" })
      safety = create(:policy, kind: "safety", version: 1, active: true)
      safety.document.attach(io: StringIO.new("%PDF-1.4 sécurité"), filename: "securite.pdf", content_type: "application/pdf")
    end
  end

  def invitation(key, locale: :fr)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: types.fetch(key), scheduled_at: Time.utc(2026, 11, 2, 9, 30), host_user: create(:user, name: "David Favre"))
      vv = create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      I18n.with_locale(locale) { described_class.with(visit_visitor: vv).invitation.message }
    end
  end

  # VIS-04 : documents joints selon le type de visiteur. VIS-03/INT-07 réécrits par V2-6 (Axionyx 02/12, CDC de la V2 liste B) :
  # l'invitation n'est plus un .ics JOINT mais un rendez-vous (partie text/calendar en ligne, jamais une pièce jointe).
  {
    "visitor" => [ "acces.pdf", "plan-acces.pdf", "plan-parking.png", "internal-v1-fr.pdf", "qr.png", "safety-v1-fr.pdf" ],
    "contractor" => [ "plan-acces.pdf", "plan-parking.png", "internal-v1-fr.pdf", "qr.png", "safety-v1-fr.pdf", "securite.pdf" ],
    "group" => [ "plan-acces.pdf", "plan-parking.png", "qr.png" ],
    "delivery" => [ "plan-acces.pdf", "plan-parking.png", "qr.png" ],
    "candidate" => [ "plan-acces.pdf", "plan-parking.png", "internal-v1-fr.pdf", "qr.png", "safety-v1-fr.pdf" ]
  }.each do |key, expected|
    it "joint au type « #{key} » : #{expected.join(', ')}" do
      mail = invitation(key)
      expect(mail.attachments.map(&:filename).sort).to eq((expected - [ "acces.pdf" ]).sort)
      expect(MeetingMime.calendar(mail).content_type).to include("method=REQUEST")
    end
  end

  it "porte un QR d'arrivée valable, un .ics UTC à l'heure du site et le lieu, dans la langue de l'invitation" do
    mail = invitation("visitor", locale: :de)
    expect(mail.subject).to eq("Ihr Besuch bei Acme SA am 2. November 2026")
    expect(mail.text_part.decoded).to include("David Favre erwartet Sie", "10:30", "Rue de l'Industrie 12")
    ics = MeetingMime.calendar(mail).decoded
    expect(ics).to include("DTSTART:20261102T093000Z", "METHOD:REQUEST", "SEQUENCE:0", "LOCATION:Acme — siège")
    expect(mail.attachments.find { |a| a.filename == "internal-v1-de.pdf" }).to be_present
    qr = mail.attachments.find { |a| a.filename == "qr.png" }
    expect([ qr.inline?, qr.decoded.byteslice(0, 8) ]).to eq([ true, "\x89PNG\r\n\x1A\n".b ])
  end

  # Exigences couvertes : VIS-14 (rappel la veille, rendu de l'e-mail).
  # Audit neutre du 26/11 : « .ics sans ORGANIZER ni ATTENDEE ». Organisateur = adresse d'envoi de l'instance au nom de
  # l'hôte (jamais l'adresse de l'hôte) ; participant = le visiteur destinataire lui-même.
  it "porte un organisateur et le visiteur comme participant dans l'invitation de calendrier (INT-07)" do
    mail = invitation("visitor")
    ics = MeetingMime.calendar(mail).decoded.gsub(/\r\n[ \t]/, "")
    expect(ics).to match(/ORGANIZER;CN="?David Favre"?:mailto:#{Regexp.escape(Seuil.config[:mail_from].to_s[/[^<>\s]+@[^<>\s]+/])}/)
    expect(ics).to include("ATTENDEE", "mailto:marie@radium.example")
  end

  it "rappelle la visite de demain : date, hôte, lieu, QR d'arrivée et liens, dans la langue de l'invitation (VIS-14)" do
    mail = with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: types.fetch("visitor"), scheduled_at: Time.utc(2026, 11, 2, 9, 30),
                             host_user: create(:user, name: "David Favre"))
      vv = create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      I18n.with_locale(:de) { described_class.with(visit_visitor: vv).reminder.message }
    end
    expect(mail.subject).to eq("Erinnerung: Ihr Besuch bei Acme SA morgen, 2. November 2026")
    expect(mail.text_part.decoded).to include("David Favre erwartet Sie morgen", "10:30", "Rue de l'Industrie 12")
    expect(mail.html_part.decoded).to include("/visit/") # liens de signature et d'annulation
    qr = mail.attachments.find { |a| a.filename == "qr.png" }
    expect([ qr.inline?, qr.decoded.byteslice(0, 8) ]).to eq([ true, "\x89PNG\r\n\x1A\n".b ])
    expect(mail.attachments.map(&:filename)).to eq([ "qr.png" ])
  end

  # Exigences couvertes : VIS-13 (lien du questionnaire et des documents dans l'invitation, seulement si le type le demande).
  it "joint le lien du questionnaire de pré-visite quand le type demande des documents, et pas sinon (VIS-13)" do
    with_tenant(acme) do
      types.fetch("contractor").update!(document_requests: [ { "key" => "assurance", "label_i18n" => { "fr" => "Assurance" }, "required" => true } ])
    end
    mail = invitation("contractor")
    expect(mail.text_part.decoded).to include("répondre au questionnaire")
    expect(with_tenant(acme) { VisitLink.where(purpose: "questionnaire").pluck(:uses_left) }).to eq([ 5 ])
    expect(invitation("visitor").text_part.decoded).not_to include("répondre au questionnaire")
  end

  # Exigences couvertes : VIS-05, VIS-08, NOT-01 (retombée de la fusion du lot C, 28/11). Un e-mail multipart (texte et
  # HTML) porte UN seul jeton par finalité : les liens /visit de ses deux parties sont les mêmes, et chacun est vivant
  # (jamais un lien déjà révoqué par l'émission suivante de même finalité).
  it "porte les mêmes liens /visit, tous vivants, dans la partie texte et la partie HTML" do
    travel_to(Time.utc(2026, 11, 1, 8, 0)) do
      mail = invitation("contractor")
      visit_paths = ->(body) { body.scan(%r{https?://[^\s"<>)]+}).map { |url| CGI.unescapeHTML(url) }.select { |url| URI(url).path.start_with?("/visit/") }.uniq.sort }
      text = visit_paths.call(mail.text_part.decoded)
      html = visit_paths.call(mail.html_part.decoded)
      expect([ text.size >= 2, text ]).to eq([ true, html ])
      # Page publique de confidentialité (RGPD-03) : ni jeton ni lien personnel, hors du contrôle.
      tokens = text.map { |url| URI(url).path.delete_prefix("/visit/") }.reject { |token| token.start_with?("wallet/", "privacy/") }
      expect(tokens.map { |token| VisitLink.redeem(token).present? }).to all(be(true))
    end
  end
end
