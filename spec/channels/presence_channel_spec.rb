# frozen_string_literal: true

require "rails_helper"

# Canal des présents (REC-02) : flux suivis selon le rôle et le registre partagé (Q-L2-1), signal sans donnée.
RSpec.describe PresenceChannel, :roles, type: :channel do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  def session_for(role)
    user = create(:user)
    with_tenant(acme) { create(:role_assignment, user: user, role: Role.built_in.find_by!(key: role)) }
    create(:session, user: user, tenant: acme)
  end

  def share!(tenant)
    site_tenant = hall.site_tenant_for(tenant)
    site_tenant.update!(settings: site_tenant.site_settings.merge(shared_registry: true).to_h)
  end

  before { Seuil::Permissions.install_built_in_roles! }

  it "suit le flux de l'entité courante seulement tant que le registre n'est pas partagé des deux côtés" do
    stub_connection(current_session: session_for("reception"))
    subscribe(site: hall.public_id)
    expect(subscription).to be_confirmed
    expect(subscription).to have_stream_from(described_class.stream_for_tenant(hall, acme.id))
    expect(subscription).not_to have_stream_from(described_class.stream_for_tenant(hall, globex.id))
  end

  it "suit aussi Globex pour la réception quand les deux entités partagent, jamais pour la sécurité" do
    share!(acme)
    share!(globex)
    stub_connection(current_session: session_for("reception"))
    subscribe(site: hall.public_id)
    expect(subscription).to have_stream_from(described_class.stream_for_tenant(hall, globex.id))
    stub_connection(current_session: session_for("security"))
    subscribe(site: hall.public_id)
    expect(subscription).to be_confirmed
    expect(subscription).not_to have_stream_from(described_class.stream_for_tenant(hall, globex.id))
  end

  it "ne donne à l'hôte que le flux de ses propres visiteurs (G5 PC1)" do
    session = session_for("host")
    stub_connection(current_session: session)
    subscribe(site: hall.public_id)
    expect(subscription).to have_stream_from(described_class.stream_for_host(hall, acme.id, session.user_id))
    expect(subscription).not_to have_stream_from(described_class.stream_for_tenant(hall, acme.id))
    expect { described_class.changed!(hall, acme, host_user_id: session.user_id) }
      .to have_broadcasted_to(described_class.stream_for_host(hall, acme.id, session.user_id)).with(type: "changed")
  end

  it "coupe le flux de Globex quand le partage est retiré après l'abonnement (G5 PC1)" do
    share!(acme)
    share!(globex)
    stub_connection(current_session: session_for("reception"))
    subscribe(site: hall.public_id)
    hall.site_tenant_for(globex).update!(settings: hall.site_tenant_for(globex).site_settings.merge(shared_registry: false).to_h)
    subscription.send(:reauthorize!)
    expect(subscription).to have_stream_from(described_class.stream_for_tenant(hall, acme.id))
    expect(subscription).not_to have_stream_from(described_class.stream_for_tenant(hall, globex.id))
    expect(transmissions.last).to eq("type" => "changed")
  end

  it "coupe tout et prévient la vue quand la session expire après l'abonnement" do
    session = session_for("reception")
    stub_connection(current_session: session)
    subscribe(site: hall.public_id)
    session.update!(expires_at: 1.minute.ago)
    subscription.send(:reauthorize!)
    expect(subscription.streams).to be_empty
    expect(transmissions.last).to eq("type" => "revoked")
  end

  it "revérifie par minuterie toutes les 60 s (G5 de contrôle du PC1)" do
    expect(described_class.periodic_timers.map(&:last)).to eq([ { every: 60.seconds } ])
    stub_connection(current_session: session_for("reception"))
    subscribe(site: hall.public_id)
    allow(subscription).to receive(:reauthorize!)
    subscription.instance_exec(&described_class.periodic_timers.first.first) # ce que la minuterie exécute
    expect(subscription).to have_received(:reauthorize!)
  end

  it "sérialise les revérifications concurrentes et ignore une rafale de demandes (G5 de contrôle du PC1)" do
    share!(acme)
    share!(globex)
    stub_connection(current_session: session_for("reception"))
    subscribe(site: hall.public_id)
    hall.site_tenant_for(globex).update!(settings: hall.site_tenant_for(globex).site_settings.merge(shared_registry: false).to_h)
    calls = 0
    allow(subscription).to receive(:authorized_streams).and_wrap_original do |original|
      calls += 1
      sleep 0.2
      original.call
    end
    allow(subscription).to receive(:stop_all_streams).and_call_original
    [ Thread.new { subscription.send(:reauthorize!) }, Thread.new { sleep 0.05; subscription.send(:reauthorize!) } ].each(&:join)
    expect(calls).to eq(1) # la seconde exécution n'entre pas pendant la première
    expect(subscription).to have_received(:stop_all_streams).once
    subscription.send(:reauthorize!, force: false) # demande d'une rafale, juste après : ignorée
    expect(calls).to eq(1)
  end

  it "demande aux abonnés du site de revérifier leurs droits quand l'administrateur change le partage" do
    expect { described_class.reauthorize_site!(hall) }
      .to have_broadcasted_to(described_class.stream_for_tenant(hall, globex.id)).with(type: "reauthorize")
  end

  it "refuse un rôle sans permission de présence, session valable, sur un site de l'entité" do
    role = with_tenant(acme) { Role.create!(tenant: acme, key: "visits_only", name_i18n: { "fr" => "Visites" }, permissions: [ "visits.read_own" ]) }
    user = create(:user)
    with_tenant(acme) { create(:role_assignment, user: user, role: role) }
    stub_connection(current_session: create(:session, user: user, tenant: acme))
    subscribe(site: hall.public_id)
    expect(subscription).to be_rejected
  end

  it "diffuse un simple signal, sans aucune donnée de visiteur" do
    expect { described_class.changed!(hall, acme) }
      .to have_broadcasted_to(described_class.stream_for_tenant(hall, acme.id)).with(type: "changed")
  end

  it "refuse un site inconnu et un utilisateur sans rôle" do
    stub_connection(current_session: session_for("reception"))
    subscribe(site: "inconnu")
    expect(subscription).to be_rejected
    stub_connection(current_session: create(:session, user: create(:user), tenant: acme))
    subscribe(site: hall.public_id)
    expect(subscription).to be_rejected
  end

  # Exigences couvertes : NOT-05 (l'assistant suit en temps réel les visiteurs de l'hôte qui lui délègue, dans l'entité de
  # la délégation seulement, jusqu'au retrait ; G5 Axionyx du 13/11).
  it "donne à l'assistant le flux de l'hôte qui lui délègue DANS SON ENTITÉ, et le coupe au retrait de la délégation" do
    assistant = session_for("host")
    boss = with_tenant(acme) { create(:role_assignment, role: Role.built_in.find_by!(key: "host")).user }
    with_tenant(globex) { create(:role_assignment, user: boss, role: Role.built_in.find_by!(key: "host")) } # hôte chez Globex aussi
    preference = with_tenant(acme) { NotificationPreference.create!(user: boss, delegate_user: assistant.user, delegated_at: Time.current) }
    stub_connection(current_session: assistant)
    subscribe(site: hall.public_id)
    delegated = described_class.stream_for_host(hall, acme.id, boss.id)
    expect(subscription).to have_stream_from(described_class.stream_for_host(hall, acme.id, assistant.user_id))
    expect(subscription).to have_stream_from(delegated)
    expect(subscription).not_to have_stream_from(described_class.stream_for_host(hall, globex.id, boss.id)) # l'hôte chez Globex
    expect { described_class.changed!(hall, acme, host_user_id: boss.id) }.to have_broadcasted_to(delegated)
    expect { described_class.changed!(hall, globex, host_user_id: boss.id) }.not_to have_broadcasted_to(delegated)
    with_tenant(acme) { preference.update!(delegate_user: nil, delegated_at: nil) }
    subscription.send(:reauthorize!)
    expect(subscription.streams).to eq([ described_class.stream_for_host(hall, acme.id, assistant.user_id) ])
  end

  # Revue sécurité 7262eba (LOW-1) : le flux de l'hôte est lié à l'entité de sa session.
  it "ne signale à l'hôte d'Acme que les visiteurs d'Acme, jamais ceux qu'il reçoit chez Globex" do
    session = session_for("host")
    with_tenant(globex) { create(:role_assignment, user: session.user, role: Role.built_in.find_by!(key: "host")) } # hôte chez Globex aussi
    stub_connection(current_session: session)
    subscribe(site: hall.public_id)
    expect(subscription.streams).to eq([ described_class.stream_for_host(hall, acme.id, session.user_id) ])
    expect { described_class.changed!(hall, globex, host_user_id: session.user_id) }
      .not_to have_broadcasted_to(described_class.stream_for_host(hall, acme.id, session.user_id))
  end
end
