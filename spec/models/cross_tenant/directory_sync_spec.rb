# frozen_string_literal: true

require "rails_helper"

# Synchronisation complète de l'annuaire (INT-01) et ses tests négatifs (plan du lot 2, §4.5).
RSpec.describe CrossTenant::DirectorySync, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:reception_dn) { "cn=seuil-reception,ou=groups,dc=acme,dc=example" }
  let(:people) do
    [
      person(guid: "g-1", login: "a.martin", name: "Anne Martin", email: "a.martin@acme.example", department: "Accueil",
             phone: "+41 21 000 00 01", groups: [ reception_dn ]),
      person(guid: "g-2", login: "d.favre", name: "David Favre", manager_login: "b.keller"),
      person(guid: "g-3", login: "b.keller", name: "Beat Keller"),
      person(guid: "g-4", login: "e.parti", name: "Ex Parti", active: false)
    ]
  end

  def person(**attributes) = Seuil::Adapters::Directory::Person.new(**attributes)

  def directory(list = people)
    Seuil::Adapters::Directory::Fake.new(people: list.index_by(&:login))
  end

  def global_actions
    CrossTenant::AuditTrail.global_events.map(&:action)
  end

  before { with_tenant(acme) { GroupRoleMapping.create!(group_dn: reception_dn, role: Role.built_in.find_by!(key: "reception")) } }

  it "crée les comptes, relie le responsable même créé après, déduit les rôles et ne projette pas un inconnu désactivé" do
    result = described_class.run(directory: directory)
    expect(result.status).to eq(:synced)
    expect(result.counts).to include("seen" => 4, "created" => 3, "deactivated" => 0)
    expect(User.find_by!(login: "d.favre").manager.login).to eq("b.keller")
    expect(User.find_by(login: "e.parti")).to be_nil
    anne = User.find_by!(login: "a.martin")
    expect([ anne.email, anne.department, anne.phone ]).to eq([ "a.martin@acme.example", "Accueil", "+41 21 000 00 01" ])
    expect(with_tenant(acme) { RoleAssignment.where(user: anne).map { |a| a.role.key } }).to eq([ "reception" ])
    expect(global_actions).to include("directory.synced")
  end

  # Audit neutre du 26/11 : « La synchronisation automatique n'est pas journalisée » (journal de l'entité). Chaque entité
  # active voit la passe dans son journal, sans aucun compteur (les comptes sont ceux de toute l'installation).
  it "inscrit la synchronisation dans le journal de chaque entité active, sans compteur" do
    described_class.run(directory: directory, trigger: "schedule")
    event = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "directory.synced" }
    expect(event&.after_data).to eq("trigger" => "schedule", "scope" => "installation")
  end

  it "met à jour un compte existant (nom, e-mail, service, téléphone, responsable)" do
    described_class.run(directory: directory)
    changed = people.map { |p| p.login == "a.martin" ? p.with(name: "Anne Martin-Rey", department: "Direction", manager_login: "b.keller") : p }
    described_class.run(directory: directory(changed))
    anne = User.find_by!(login: "a.martin")
    expect([ anne.name, anne.department, anne.manager.login ]).to eq([ "Anne Martin-Rey", "Direction", "b.keller" ])
  end

  it "désactive un compte absent ou désactivé dans l'annuaire, ferme ses sessions et journalise sans nom" do
    gone = create(:user, login: "z.sorti", ad_guid: "g-9")
    disabled = create(:user, login: "e.parti", ad_guid: "g-4")
    10.times { |i| create(:user, login: "reste#{i}", ad_guid: "r-#{i}") }
    others = 10.times.map { |i| person(guid: "r-#{i}", login: "reste#{i}", name: "Reste #{i}") }
    create(:session, user: gone)
    create(:session, user: disabled)

    result = described_class.run(directory: directory(people + others))
    expect(result.counts["deactivated"]).to eq(2)
    expect([ gone.reload.active, disabled.reload.active ]).to eq([ false, false ])
    expect(gone.deactivated_at).to be_present
    expect(Session.where(user: [ gone, disabled ])).to be_empty
    event = CrossTenant::AuditTrail.global_events.select { |e| e.action == "user.deactivated" }.map(&:after_data)
    expect(event).to contain_exactly({ "reason" => "absent", "sessions_closed" => 1 }, { "reason" => "disabled", "sessions_closed" => 1 })
    expect(CrossTenant::AuditTrail.global_events.map(&:after).compact.join).not_to include("z.sorti", "Ex Parti")
  end

  it "réactive un compte revenu actif dans l'annuaire" do
    back = create(:user, login: "a.martin", ad_guid: "g-1", active: false, deactivated_at: 1.day.ago)
    result = described_class.run(directory: directory)
    expect(result.counts["reactivated"]).to eq(1)
    expect(back.reload).to have_attributes(active: true, deactivated_at: nil)
    expect(global_actions).to include("user.reactivated")
  end

  it "ne désactive jamais un compte local de secours (TOTP), absent de l'annuaire par nature" do
    rescue_account = create(:user, :local, login: "secours")
    described_class.run(directory: directory)
    expect(rescue_account.reload.active).to be(true)
  end

  describe "annuaire injoignable, incomplet ou vide" do
    let!(:staff) { create(:user, login: "a.martin", ad_guid: "g-1") }

    it "n'écrit rien et journalise l'arrêt (annuaire injoignable ou réponse incomplète)" do
      broken = directory
      allow(broken).to receive(:each_user).and_raise(Seuil::Adapters::Directory::Base::Unavailable, "code 4")
      result = described_class.run(directory: broken)
      expect([ result.status, result.reason ]).to eq([ :aborted, :unavailable ])
      expect(staff.reload.active).to be(true)
      expect(global_actions).to include("directory.sync_aborted")
      expect(global_actions).not_to include("directory.synced")
    end

    it "n'écrit rien quand l'annuaire ne renvoie personne" do
      result = described_class.run(directory: directory([]))
      expect(result.reason).to eq(:empty)
      expect(staff.reload.active).to be(true)
    end
  end

  describe "garde-fou des 20 % (Q-L2-10)" do
    let!(:staff) { 10.times.map { |i| create(:user, login: "agent#{i}", ad_guid: "a-#{i}") } }
    let(:remaining) { staff.first(7).map { |u| person(guid: u.ad_guid, login: u.login, name: u.name) } }

    it "s'arrête sans rien écrire si plus de 20 % des comptes actifs seraient désactivés" do
      result = described_class.run(directory: directory(remaining))
      expect([ result.status, result.reason ]).to eq([ :aborted, :guard ])
      expect(result.counts).to eq("deactivations" => 3, "active" => 10, "affected_tenants" => [])
      expect(User.where(active: false)).to be_empty
      expect(User.count).to eq(10) # même les créations attendent la reprise
    end

    it "alerte par e-mail les administrateurs des entités touchées, une fois par jour, sans nom (G5 de contrôle du PC1)" do
      admin = create(:user, login: "admin.acme", email: "admin@acme.example")
      with_tenant(acme) do
        create(:role_assignment, user: admin, role: Role.built_in.find_by!(key: "admin"))
        create(:role_assignment, user: staff.last, role: Role.built_in.find_by!(key: "host"))
      end
      2.times { described_class.run(directory: directory(remaining)) }
      notifications = with_tenant(acme) { Notification.where(template: "admin_mailer.directory_sync_aborted").to_a }
      expect(notifications.map(&:recipient)).to eq([ "admin@acme.example" ])
      mail = with_tenant(acme) { AdminMailer.with(tenant: acme, deactivations: 3, active: 10).directory_sync_aborted.message }
      body = [ mail.subject, mail.text_part.decoded, mail.html_part.decoded ].join
      expect(body).to include("3", "10", "Annuaire")
      expect(body).not_to include(*staff.map(&:login), *staff.map(&:name))
    end

    it "passe quand un administrateur de la plateforme force après vérification, et le journal le dit" do
      result = described_class.run(directory: directory(remaining), force: true, actor: "b.keller", trigger: "manual",
                                   authorized_tenant_ids: :all)
      expect(result.counts["deactivated"]).to eq(3)
      synced = CrossTenant::AuditTrail.global_events.reverse.find { |e| e.action == "directory.synced" }
      expect(synced.after_data).to include("forced" => true, "trigger" => "manual")
      expect(synced.actor_label).to eq("b.keller")
    end

    it "ne laisse forcer qu'un administrateur de toutes les entités touchées (G5 PC1 : Globex ne désactive pas Acme)" do
      globex = create(:tenant, :globex)
      with_tenant(acme) { create(:role_assignment, user: staff.last, role: Role.built_in.find_by!(key: "host")) }
      result = described_class.run(directory: directory(remaining), force: true, authorized_tenant_ids: [ globex.id ])
      expect([ result.status, result.reason ]).to eq([ :aborted, :force_scope ])
      expect(result.counts["affected_tenants"]).to eq([ acme.public_id ])
      expect(User.where(active: false)).to be_empty
      result = described_class.run(directory: directory(remaining), force: true, authorized_tenant_ids: [ acme.id, globex.id ])
      expect(result.counts["deactivated"]).to eq(3)
    end

    it "garde dès le premier départ quand il dépasse 20 % des comptes actifs (petit annuaire)" do
      expect(described_class.guard_tripped?(1, 4)).to be(true)
      expect(described_class.guard_tripped?(2, 10)).to be(false)
      expect(described_class.guard_tripped?(3, 10)).to be(true)
      expect(described_class.guard_tripped?(0, 0)).to be(false)
    end
  end

  it "refuse une seconde passe simultanée (verrou applicatif)" do
    # Connexion MySQL distincte : les tests transactionnels partagent sinon une seule connexion entre threads.
    config = ActiveRecord::Base.connection_db_config.configuration_hash
    other = Mysql2::Client.new(host: config[:host], port: config[:port], username: config[:username],
                               password: config[:password], database: config[:database])
    other.query("SELECT GET_LOCK('#{described_class::LOCK_NAME}', 0)")
    expect(described_class.run(directory: directory).status).to eq(:busy)
    expect(User.count).to eq(0)
  ensure
    other&.query("SELECT RELEASE_LOCK('#{described_class::LOCK_NAME}')")
    other&.close
  end

  it "est lancée toutes les heures par DirectorySyncJob, sans entité" do
    allow(Seuil::Adapters).to receive(:for).with(:directory).and_return(directory)
    expect(DirectorySyncJob.tenant_optional).to be(true)
    expect(DirectorySyncJob.perform_now.status).to eq(:synced)
    expect(YAML.load_file(Rails.root.join("config/recurring.yml")).dig("production", "directory_sync", "class")).to eq("DirectorySyncJob")
  end
end
