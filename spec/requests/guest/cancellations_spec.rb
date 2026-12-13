# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-08, NOT-01
RSpec.describe "Annulation de sa venue par le lien de l'invitation (VIS-08)" do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:visit) { with_tenant(acme) { create(:visit, site: site, scheduled_at: 2.days.from_now) } }
  let(:marie) { with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, email: "marie@radium.example")) } }
  let(:pierre) { with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, email: "pierre@radium.example")) } }

  def link_for(vv, purpose: "cancel") = with_tenant(acme) { VisitLink.issue!(visit: visit, visitor: vv.visitor, purpose: purpose) }.last

  it "annule la participation, puis la visite quand plus personne ne vient ; le lien ne sert qu'une fois" do
    marie_token = link_for(marie)
    pierre_token = link_for(pierre)
    sign_token = link_for(marie, purpose: "sign")
    post "/visit/#{marie_token}/cancellation"
    expect(response).to have_http_status(:created)
    with_tenant(acme) { expect([ marie.reload.status, visit.reload.status ]).to eq(%w[cancelled expected]) }
    get "/visit/#{sign_token}"
    expect(response).to have_http_status(:gone) # liens de la participation révoqués
    post "/visit/#{marie_token}/cancellation"
    expect(response).to have_http_status(:gone)
    post "/visit/#{pierre_token}/cancellation"
    with_tenant(acme) do
      # V2-6 : chaque annulation par un visiteur incrémente la SEQUENCE (son CANCEL l'emporte) : Marie puis Pierre.
      expect(visit.reload).to have_attributes(status: "cancelled", calendar_sequence: 2)
      event = AuditEvent.where(action: "visit.cancelled").last
      expect([ event.after_data["by"], event.after_data["participation"], event.ip, event.user_agent ]).to eq([ "visitor", pierre.public_id, nil, nil ])
    end
  end

  # Audit neutre du 26/11 : la page disait « Votre hôte en est informé », mais l'hôte ne recevait ni e-mail ni avis.
  it "prévient l'hôte par e-mail de l'annulation, sans détail du visiteur au-delà de son nom" do
    host = with_tenant(acme) { visit.host_user.tap { |u| u.update!(email: "hote@acme.example") } }
    post "/visit/#{link_for(marie)}/cancellation"
    expect(response).to have_http_status(:created)
    row = with_tenant(acme) { Notification.find_by(template: "host_mailer.visitor_cancelled") }
    expect([ row&.recipient, row&.visit_id ]).to eq([ host.email, visit.id ])
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).each { |j| ActiveJob::Base.execute(j.arguments) }
    # V2-6 : le visiteur reçoit aussi l'annulation de son rendez-vous ; l'avis à l'hôte est le message adressé à l'hôte.
    mail = ActionMailer::Base.deliveries.find { |m| m.to == [ host.email ] }
    expect(mail).to be_present
    expect(mail.subject).to include("annul")
    expect(mail.text_part.decoded).not_to include("marie@radium.example")
  end

  it "refuse un lien de signature présenté pour annuler, et joint le lien d'annulation à l'invitation" do
    post "/visit/#{link_for(marie, purpose: 'sign')}/cancellation"
    expect(response).to have_http_status(:not_found)
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: marie).invitation.message }
    expect(mail.text_part.decoded.scan(%r{/visit/\S+}).size).to be >= 1
    with_tenant(acme) { expect(VisitLink.where(purpose: "cancel", revoked_at: nil).count).to eq(1) }
  end

  it "limite les essais par jeton (10 par heure)", :frozen_clock do
    Rack::Attack.cache.store.clear
    token = link_for(marie)
    11.times { post "/visit/#{token}/cancellation" }
    expect(response).to have_http_status(:too_many_requests)
  ensure
    Rack::Attack.cache.store.clear
  end
end
