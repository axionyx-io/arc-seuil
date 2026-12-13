# frozen_string_literal: true

require "rails_helper"

# Plan du lot 1 §4.5 (branches 10, 15, 19) : non-fuite entre entités et contenu minimal (NOT-04) des e-mails.
RSpec.describe "E-mails : non-fuite entre entités et contenu minimal (NOT-01, NOT-04)", :roles do
  let(:acme) { create(:tenant, :acme, default_locale: "de") }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:check_in) do
    with_tenant(acme) do
      host = create(:user, name: "David Favre", email: "d.favre@acme.example")
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example", phone: "+41 21 555 55 55")
      visit = create(:visit, site: hall, host_user: host, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: hall, answers: { "vehicle" => "VD 123" })
    end
  end

  before do
    hall.site_tenant_for(acme).update_settings!(texts: { "waiting_area" => { "de" => "Lounge EG" } })
    hall.site_tenant_for(globex).update_settings!(texts: { "waiting_area" => { "de" => "Globex-Lounge" } })
    with_tenant(globex) { create(:policy, title_i18n: { "fr" => "Charte Globex" }) }
  end

  describe "HostMailer#visitor_arrived (NOT-01)" do
    def render = with_tenant(acme) { I18n.with_locale(:de) { HostMailer.with(check_in: check_in).visitor_arrived.message } }

    it "donne nom, entreprise, lieu d'attente, site et heure dans la langue de l'entité" do
      mail = render
      expect(mail.to).to eq([ "d.favre@acme.example" ])
      expect(mail.subject).to eq("Ihr Besuch ist eingetroffen: Marie Curie (Radium SA)")
      expect(mail.text_part.decoded).to include("Hall commun", "Lounge EG", "Firma: Radium SA")
      expect(mail.html_part.decoded).to include("Lounge EG")
    end

    it "dit « Gruppe » pour un type de groupe seulement, sinon le nombre de visiteurs (PC3)" do
      with_tenant(acme) do
        check_in.visit.update!(participants_count: 2)
        create(:visit_visitor, visit: check_in.visit, visitor: check_in.visitor)
        create(:visit_visitor, visit: check_in.visit, visitor: create(:visitor, last_name: "Langevin"))
      end
      text = render.text_part.decoded
      expect(text).to include("Besuch mit 2 Personen")
      expect(text).not_to include("Gruppe")
      # Audit neutre du 26/11 : un groupe de visiteurs NOMMÉS dit le nombre de visiteurs dans l'avis de chacun ; « Gruppe »
      # ne vaut que pour le responsable seul (borne : nombre de participants).
      with_tenant(acme) { check_in.visit.visitor_type.update!(group_visit: true) }
      expect(render.text_part.decoded).to include("Besuch mit 2 Personen")
      with_tenant(acme) { check_in.visit.visit_visitors.where.not(visitor_id: check_in.visitor_id).delete_all }
      expect(render.text_part.decoded).to include("Gruppe mit 2 Personen")
    end

    it "ne contient ni coordonnées du visiteur, ni réponses, ni photo, ni règlement, ni rien de Globex (NOT-04)" do
      mail = render
      body = [ mail.subject, mail.text_part.decoded, mail.html_part.decoded ].join
      expect(body).not_to include("marie@radium.example", "+41 21 555", "VD 123", "Globex", "Charte")
      expect(mail.attachments).to be_empty
      expect(body).not_to match(/<img|signature|Unterschrift/i)
    end
  end

  it "refuse de mettre en file une notification sans entité (le job porte l'entité de la visite)" do
    notification = with_tenant(acme) { create(:notification, visit: check_in.visit) }
    expect { NotificationDeliveryJob.perform_later(notification, "HostMailer", "visitor_arrived", { check_in: check_in }) }
      .to raise_error(ApplicationJob::TenantRequired)
  end

  describe "VisitorMailer#invitation (VIS-03, NOT-02)" do
    let(:invited) do
      with_tenant(acme) do
        visit = create(:visit, site: hall, host_user: create(:user, name: "David Favre"), purpose: "Négociation confidentielle")
        create(:visit_visitor, visit: visit, visitor: check_in.visitor)
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Autre", last_name: "Invité", email: "autre@x.example"))
      end
    end

    it "ne cite ni Globex, ni le motif, ni l'autre invité, ni un règlement signé ; QR utilisable seulement sous Acme" do
      mail = with_tenant(acme) { I18n.with_locale(:fr) { VisitorMailer.with(visit_visitor: VisitVisitor.where(visit: invited.visit).first).invitation.message } }
      body = [ mail.subject, mail.text_part.decoded, mail.html_part.decoded ].join
      expect(body).not_to include("Globex", "Négociation", "Invité", "autre@x.example", "Charte")
      expect(mail.attachments.map(&:filename)).not_to include(match(/globex/i))
      expect(mail.attachments.map(&:filename).grep(/signature/)).to eq([])
      token = QrToken.verify!(with_tenant(acme) { QrToken.arrival(VisitVisitor.where(visit: invited.visit).first, origin: "invitation") }, :arrival)
      expect(token.tenant_public_id).to eq(acme.public_id)
    end
  end

  describe "VisitorMailer#updated et #cancelled (VIS-08)" do
    it "ne citent ni Globex, ni le motif, ni un autre invité ; .ics de même UID, SEQUENCE incrémentée" do
      vv = with_tenant(acme) do
        visit = create(:visit, site: hall, host_user: create(:user, name: "David Favre"), purpose: "Négociation confidentielle", calendar_sequence: 2)
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Autre", last_name: "Invité"))
        create(:visit_visitor, visit: visit, visitor: check_in.visitor)
      end
      %i[updated cancelled].each do |action|
        mail = with_tenant(acme) { I18n.with_locale(:fr) { VisitorMailer.with(visit_visitor: vv).public_send(action).message } }
        body = [ mail.subject, mail.text_part.decoded, mail.html_part.decoded ].join
        expect(body).not_to include("Globex", "Négociation", "Invité")
        ics = MeetingMime.calendar(mail).decoded
        expect(ics).to include("UID:#{vv.visit.public_id}@arc-seuil", "SEQUENCE:2")
      end
    end
  end

  # Refonte visuelle 27/11, point 18 (démonstration, NOT-07 et URG-07) : l'e-mail qui remet un SMS ne porte que le texte
  # du SMS de SA notification, sous la portée de son entité ; une notification de Globex n'est jamais lisible sous Acme.
  describe "DemoSmsMailer#sms (NOT-01, NOT-04)" do
    it "porte le texte du SMS de l'entité seulement, numéro masqué, rien de Globex ni du visiteur" do
      sms = with_tenant(acme) do
        create(:notification, channel: "sms", template: "sms.evacuation", recipient: "+41215555555", visit: check_in.visit, status: "sent",
                              simulated: true, demo_body: "Alerte : évacuez Hall commun.")
      end
      mail = with_tenant(acme) { I18n.with_locale(:fr) { DemoSmsMailer.with(sms_notification: sms).sms.message } }
      body = [ mail.subject, mail.text_part ? mail.text_part.decoded : mail.body.decoded ].join
      expect(body).to include("Alerte : évacuez Hall commun.", "+41•••55")
      expect(body).not_to include("Globex", "Curie", "marie@radium.example", "+41215555555", "+41 21 555")
      foreign = with_tenant(globex) { create(:notification, channel: "sms", template: "sms.evacuation", recipient: "+41790000000", status: "sent", demo_body: "Globex secret") }
      expect { with_tenant(acme) { DemoSmsMailer.with(sms_notification: foreign).sms.message } }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end
end
