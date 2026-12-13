# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : VIS-16 (approbation), ADM-09 (rôles). Scénario d'installation neuve demandé par Axionyx
# (14/11 12h11 et 14h07) : base vide, SANS seeds → seuil:install → le premier administrateur détient « Approuver les
# visites » (rôles intégrés écrits par l'installation, pas par les seeds) → il approuve la première visite à approuver
# d'un hôte sans responsable, et l'invitation part.
RSpec.describe "Installation neuve puis approbation (VIS-16)", type: :request do
  before { Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:install") }
  after { FileUtils.rm_f(Dir[Rails.root.join("tmp/install-secrets-*.txt")]) }

  it "fait du premier administrateur d'une installation sans seeds un approbateur, qui approuve et déclenche l'invitation" do
    expect([ Tenant.count, Role.count, User.count ]).to eq([ 0, 0, 0 ])
    env = { "SEUIL_INSTALL_TENANT_NAME" => "Acme SA", "SEUIL_INSTALL_SECRETS_FILE" => Rails.root.join("tmp/install-secrets-#{SecureRandom.hex(4)}.txt").to_s }
    saved = env.keys.to_h { |k| [ k, ENV.fetch(k, nil) ] }
    env.each { |k, v| ENV[k] = v }
    Rake::Task["seuil:install"].reenable
    expect { Rake::Task["seuil:install"].invoke("acme", "admin.local", "Administratrice") }.to output(/Installation prête/).to_stdout
    saved.each { |k, v| ENV[k] = v }

    tenant = Tenant.find_by!(slug: "acme")
    admin = User.find_by!(login: "admin.local")
    expect(AuthContext.new(admin, tenant).can?(Seuil::Permissions::VISITS_APPROVE)).to be(true)
    ActsAsTenant.with_tenant(tenant) do
      host = create(:user, name: "Hôte sans responsable").tap { |u| create(:role_assignment, user: u) }
      type = create(:visitor_type, requires_approval: true)
      site = create(:site, tenants: [ tenant ])
      visit = create(:visit, site: site, visitor_type: type, host_user: host, created_by: host, scheduled_at: 2.days.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, email: "marie@radium.example"))
      expect(VisitApproval.on_create!(visit, host)).to be(true)
      expect(VisitApproval.approvers(visit)).to eq([ admin ])
      VisitApproval.approve!(visit.reload, admin)
      expect(visit.reload.status).to eq("expected")
      expect(VisitInvitations.deliver!(visit).size).to eq(1)
    end
  end
end
