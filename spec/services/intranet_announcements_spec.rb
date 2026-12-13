# frozen_string_literal: true

require "rails_helper"

# Annonces intranet (INT-05, Q-L2-13) : visites cochées seulement, contenu minimal, retrait à l'annulation.
RSpec.describe IntranetAnnouncements, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:adapter) { Seuil::Adapters::Intranet::Fake.new }

  def visit!(announce: true, title: nil, at: 2.days.from_now)
    with_tenant(acme) do
      visit = create(:visit, site: site, announce: announce, announcement_title: title, scheduled_at: at, purpose: "Rachat confidentiel",
                             host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA"))
      visit
    end
  end

  it "publie le titre, la date, le site et l'entreprise visiteuse, jamais un nom de personne ni le motif" do
    visit = visit!
    with_tenant(acme) { described_class.sync!(visit.reload, adapter: adapter) }
    item = adapter.feed[:items].first
    expect(item).to include(title: "Visite : Radium SA", site: "Acme — siège", company: "Radium SA", tenant: "Acme SA")
    expect(item.to_s).not_to include("Curie", "Marie", "Favre", "Rachat")
    expect(visit.reload.intranet_published_at).to be_present
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("intranet.published")
  end

  it "transmet le public visé et, seulement si l'entité l'a activé, les noms des visiteurs ; l'invitation l'annonce (VIS-12)" do
    visit = visit!
    with_tenant(acme) { visit.update!(announcement_audience: "Ventes, Direction") }
    item = with_tenant(acme) { described_class.announcement(visit.reload).to_h }
    expect(item).to include(audience: "Ventes, Direction", visitors: [])
    acme.update!(intranet_visitor_names: true)
    with_tenant(acme) { visit.update!(intranet_names: true) } # visite créée sous l'option
    item = with_tenant(acme) { described_class.announcement(visit.reload).to_h }
    expect(item[:visitors]).to eq([ "Marie Curie" ])
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: visit.visit_visitors.first).invitation.message }
    expect(mail.text_part.decoded).to include("annoncée sur l'intranet")
    acme.update!(intranet_visitor_names: false)
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: visit.reload.visit_visitors.first).invitation.message }
    expect(mail.text_part.decoded).not_to include("intranet")
  end

  it "ne publie pas une visite non cochée, retire une visite annulée et la sort du flux" do
    hidden = visit!(announce: false)
    with_tenant(acme) { described_class.sync!(hidden, adapter: adapter) }
    expect(adapter.feed[:items]).to be_empty
    shown = visit!(title: "Délégation Radium")
    with_tenant(acme) { described_class.sync!(shown.reload, adapter: adapter) }
    with_tenant(acme) { VisitChange.new(visit: shown, actor: create(:user), context: nil, scope: "this").cancel! }
    with_tenant(acme) { described_class.sync!(shown.reload, adapter: adapter) }
    expect(adapter.feed[:items]).to be_empty
    expect(with_tenant(acme) { described_class.feed.map(&:id) }).not_to include(shown.public_id)
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("intranet.withdrawn")
  end

  it "limite le flux aux 30 prochains jours de l'entité" do
    soon = visit!
    later = visit!(at: 40.days.from_now)
    ids = with_tenant(acme) { described_class.feed.map(&:id) }
    expect(ids).to include(soon.public_id)
    expect(ids).not_to include(later.public_id)
  end

  it "journalise dans l'audit l'abandon d'une erreur définitive de l'intranet" do
    visit = visit!
    broken = Seuil::Adapters::Intranet::Fake.new
    allow(broken).to receive(:publish).and_raise(Seuil::Adapters::Intranet::Base::Error, "redirection refusée")
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:intranet, tenant: acme).and_return(broken)
    with_tenant(acme) { IntranetSyncJob.perform_now(visit) }
    failed = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "intranet.failed" }
    expect(failed.after_data).to eq("reason" => "Error", "final" => true)
  end

  it "n'annonce plus dans le flux une visite déjà terminée" do
    finished = visit!(at: 3.hours.ago)
    finished.update!(duration_min: 60)
    expect(with_tenant(acme) { described_class.feed.map(&:id) }).not_to include(finished.public_id)
  end
end
