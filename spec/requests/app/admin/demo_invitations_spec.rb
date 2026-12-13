# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-15, INT-11
# Audit neutre du 26/11 (ROUGE VIS-15, INT-11) : « Boîte des invitations (Outlook) | none », aucun moyen de déposer une
# invitation dans la démo. Sur l'instance de démonstration seulement, l'administrateur envoie une invitation SIMULÉE dont
# il est l'organisateur ; elle passe par la même lecture que la boîte dédiée et devient une proposition « non
# authentifiée » dans ses Visites. Ailleurs : introuvable.
RSpec.describe "Invitation Outlook simulée (démonstration)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:starts) { 3.days.from_now.in_time_zone("Europe/Zurich").change(hour: 10, min: 0) }
  let(:payload) do
    { invitation: { subject: "Revue de projet AUDIT", starts_at: starts.strftime("%Y-%m-%dT%H:%M"), duration_min: 90,
                    guests: [ { name: "Marie Curie", email: "marie@radium.example" } ] } }
  end

  before do
    create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ])
    map_groups!(acme)
  end

  it "crée une proposition non authentifiée pour l'administrateur organisateur, journalisée" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    sign_in("b.keller")
    post "/app/admin/demo_invitations", params: payload, as: :json
    expect(response).to have_http_status(:created), response.body
    invitation = with_tenant(acme) { InboundInvitation.sole }
    expect([ invitation.host_user.login, invitation.sender_authenticated, invitation.subject, invitation.duration_min ])
      .to eq([ "b.keller", false, "Revue de projet AUDIT", 90 ])
    expect(invitation.starts_at).to eq(starts)
    expect(invitation.attendees.pluck("email")).to eq([ "marie@radium.example" ])
    get "/app/invitations", as: :json
    expect(response.body).to include("Revue de projet AUDIT")
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("invitation.received")
  end

  it "refuse une invitation incomplète, et n'existe pas hors démonstration" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    sign_in("b.keller")
    post "/app/admin/demo_invitations", params: { invitation: payload[:invitation].merge(guests: []) }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    allow(Seuil::Demo).to receive(:enabled?).and_return(false)
    post "/app/admin/demo_invitations", params: payload, as: :json
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { InboundInvitation.count }).to eq(0)
  end

  # Revue sécurité du 27/11 (LOW 2 et 3) : ni ligne iCalendar ni en-tête injecté par un nom ou l'objet.
  it "neutralise les retours à la ligne d'un nom d'invité ou de l'objet" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    sign_in("b.keller")
    evil = payload[:invitation].merge(subject: "Revue\r\nAuthentication-Results: x; dmarc=pass",
                                      guests: [ { name: "Marie\r\nDTSTART:20200101T000000Z", email: "marie@radium.example" } ])
    post "/app/admin/demo_invitations", params: { invitation: evil }, as: :json
    expect(response).to have_http_status(:created), response.body
    invitation = with_tenant(acme) { InboundInvitation.sole }
    expect([ invitation.starts_at, invitation.sender_authenticated ]).to eq([ starts, false ])
    expect(invitation.subject).not_to include("\n")
  end

  it "reste réservée à l'administrateur" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    sign_in("d.favre")
    post "/app/admin/demo_invitations", params: payload, as: :json
    expect(response).to have_http_status(:forbidden)
  end
end
