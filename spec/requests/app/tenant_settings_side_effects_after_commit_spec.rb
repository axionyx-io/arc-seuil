# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-12, ADM-01, V2-13 (contrôle de code d'Axionyx du 03/12, majeur C-M3). Le réglage de l'entité,
# ses effets en base et son journal sont dans UNE transaction ; la resynchronisation des annonces intranet (jobs) part
# APRÈS la validation seulement : jamais de job mis en file pour un réglage annulé, et un job mis en file lit le réglage
# FINAL (sinon : noms retirés à l'écran mais annonces republiées AVEC les noms).
RSpec.describe "Entité : resynchronisation intranet après la validation du réglage", :roles do
  let(:acme) { create(:tenant, :acme, intranet_visitor_names: true, intranet_visitor_names_since: 1.day.ago) }
  let(:hall) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:visit, site: hall, announce: true, scheduled_at: 2.days.from_now, intranet_published_at: Time.current) }
  end

  after { SolidQueue::Job.where(class_name: "IntranetSyncJob", finished_at: nil).delete_all }

  def jobs = SolidQueue::Job.where(class_name: "IntranetSyncJob").count

  it "ne met aucun job en file si le réglage est annulé (journal en échec)" do
    sign_in("b.keller")
    allow(Seuil::Audit).to receive(:record).and_call_original
    allow(Seuil::Audit).to receive(:record).with("tenant.updated", any_args).and_raise(ActiveRecord::StatementInvalid, "journal indisponible")
    expect { patch "/app/admin/tenant", params: { tenant: { intranet_visitor_names: false } }, as: :json }.to raise_error(ActiveRecord::StatementInvalid)
    expect(acme.reload.intranet_visitor_names).to be(true)
    expect(jobs).to eq(0)
  end

  it "met le job en file une fois le réglage validé, qui lit le réglage final" do
    baseline = ActiveRecord::Base.connection.open_transactions
    seen = []
    allow(IntranetSyncJob).to receive(:perform_later).and_wrap_original do |original, *args|
      seen << [ ActiveRecord::Base.connection.open_transactions, Tenant.find(acme.id).intranet_visitor_names ]
      original.call(*args)
    end
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { intranet_visitor_names: false } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(seen).to eq([ [ baseline, false ] ]) # hors de toute transaction applicative, réglage final
  end
end
