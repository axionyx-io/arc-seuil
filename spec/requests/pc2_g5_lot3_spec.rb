# frozen_string_literal: true

require "rails_helper"

# G5 du point de contrôle 2 du lot 3 : effacement sans visage orphelin ni lien bloquant, purge d'une entité qui
# n'arrête pas les suivantes, tâches confirmées par chaque visiteur, noms intranet liés à la date d'activation.
RSpec.describe "G5 PC2 lot 3 (RGPD-04, RGPD-02, VIS-11, VIS-12)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme, globex ]) }

  def shared_visit(tenant)
    with_tenant(tenant) do
      a = create(:visitor, first_name: "Ada", last_name: "Lovelace")
      b = create(:visitor, first_name: "Charles", last_name: "Babbage")
      visit = create(:visit, site: hall, scheduled_at: 2.days.ago, status: "left")
      [ a, b ].each { |v| create(:visit_visitor, visit: visit, visitor: v) }
      [ visit, a, b ]
    end
  end

  it "efface la photo d'un passage non signé d'une visite partagée et les liens du visiteur (plus de 500)" do
    visit, ada, = shared_visit(acme)
    with_tenant(acme) do
      check_in = create(:check_in, visit: visit, visitor: ada, site: hall, arrived_at: 2.days.ago)
      check_in.photo.attach(io: StringIO.new("png"), filename: "visage.png", content_type: "image/png")
      VisitLink.issue!(visit: visit, visitor: ada, purpose: "sign")
      expect { DataSubject.new(ada).erase! }.not_to raise_error
      expect(ActiveStorage::Attachment.where(record_type: "CheckIn", record_id: check_in.id)).to be_empty
      expect(Visitor.exists?(ada.id)).to be(false)
      expect(VisitLink.where(visitor_id: ada.id)).to be_empty
    end
  end

  it "continue la purge des autres entités quand une entité échoue" do
    calls = []
    allow_any_instance_of(RetentionPurge).to receive(:run!) do # rubocop:disable RSpec/AnyInstance
      calls << ActsAsTenant.current_tenant.slug
      raise ActiveRecord::StatementInvalid, "panne" if ActsAsTenant.current_tenant == acme
    end
    acme && globex
    expect { RetentionPurgeJob.perform_now }.not_to raise_error
    expect(calls).to include("acme", "globex")
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("purge.failed")
  end

  it "ne laisse jamais la confirmation d'un visiteur valoir pour un autre de la même visite" do
    visit, ada, charles = shared_visit(acme)
    with_tenant(acme) do
      visit.visitor_type.update!(task_templates: [ { "label_i18n" => { "fr" => "Casque" }, "kind" => "ppe", "required" => true } ])
      expect(TaskList.confirm!(TaskList.for(visit, ada), %w[t0], via: "link")).to be_empty
      expect(TaskList.missing_required?(TaskList.for(visit, charles), [])).to be(true)
      expect(TaskList.for(visit, ada).map(&:confirmed?)).to eq([ true ])
    end
  end

  it "ne publie les noms que pour les visites créées après l'activation, et resynchronise au changement" do
    old_visit = with_tenant(acme) { create(:visit, site: hall, announce: true, scheduled_at: 2.days.from_now, intranet_published_at: Time.current) }
    with_tenant(acme) { create(:visit_visitor, visit: old_visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie")) }
    map_groups!(acme)
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { intranet_visitor_names: true } }, as: :json
    expect(SolidQueue::Job.where(class_name: "IntranetSyncJob")).to exist
    new_visit = with_tenant(acme) { create(:visit, site: hall, announce: true, scheduled_at: 3.days.from_now, intranet_names: true) }
    with_tenant(acme) do
      create(:visit_visitor, visit: new_visit, visitor: create(:visitor, first_name: "Pierre", last_name: "Curie"))
      expect(IntranetAnnouncements.visitor_names(old_visit.reload)).to eq([]) # invitée avant l'activation
      expect(IntranetAnnouncements.visitor_names(new_visit.reload)).to eq([ "Pierre Curie" ])
    end
    patch "/app/admin/tenant", params: { tenant: { intranet_visitor_names: false } }, as: :json
    expect(with_tenant(acme) { IntranetAnnouncements.visitor_names(new_visit.reload) }).to eq([])
  end

  it "garde la décision de la série : créée avant l'activation, étendue après, jamais de noms (contre-G5 PC2)" do
    parent = with_tenant(acme) do
      visit = create(:visit, site: hall, announce: true, scheduled_at: 1.day.from_now, intranet_names: false,
                             recurrence: { "freq" => "weekly", "interval" => 1, "until" => 8.weeks.from_now.to_date.iso8601 })
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner"))
      visit.update_columns(created_at: 2.hours.ago) # rubocop:disable Rails/SkipsModelValidations
      visit
    end
    acme.update!(intranet_visitor_names: true, intranet_visitor_names_since: 1.hour.ago) # activée entre création et extension
    with_tenant(acme) do
      VisitRecurrence.extend!(parent.reload)
      occurrence = Visit.where(recurrence_parent: parent).order(:scheduled_at).first
      expect(occurrence).to be_present
      expect(IntranetAnnouncements.visitor_names(occurrence)).to eq([])
      expect(IntranetAnnouncements.names_published?(occurrence)).to be(false)
    end
  end
end
