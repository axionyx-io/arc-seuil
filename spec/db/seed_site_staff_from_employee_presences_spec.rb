# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261202100501_seed_site_staff_from_employee_presences")

# Exigences couvertes : URG-01, URG-03, OPT-02, V2-1 ; contrôle du code du lot A par Axionyx (majeur 2, tranché par
# Axionyx) : aucun trou à la mise à jour. Le pointage quitte le kiosque et « Ma présence » est coupée par défaut ; sans
# reprise, les employés pointés disparaîtraient de la liste d'urgence quand leur présence échoit. La migration déclare
# sur chaque site, pour chaque entité, les employés connus par le pointage (comptes actifs, encore membres de l'entité,
# ayant une présence sur ce site). Juste après, la liste d'urgence est la même (mêmes personnes, mêmes compteurs, aucun
# doublon : un employé encore pointé n'est compté qu'une fois) ; un employé connu mais parti y figure désormais aussi
# (écart volontaire, dit au rapport, section « Contradictions »).
RSpec.describe SeedSiteStaffFromEmployeePresences, :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ]) }
  let(:context) { AuthContext.new(create(:user), acme) }

  around do |example|
    verbose = ActiveRecord::Migration.verbose
    ActiveRecord::Migration.verbose = false
    example.run
  ensure
    ActiveRecord::Migration.verbose = verbose
  end

  def member(tenant, name, department: "Logistique", active: true)
    with_tenant(tenant) do
      create(:user, name: name, department: department, active: active).tap do |user|
        create(:role_assignment, tenant: tenant, user: user, role: Role.built_in.find_by!(key: "host"), source: "manual")
      end
    end
  end

  def roster = ActsAsTenant.with_tenant(acme) { CrossTenant::Emergency.roster(hall, context, journal: false) }

  before { Seuil::Permissions.install_built_in_roles! }

  it "laisse la liste d'urgence identique juste après la mise à jour (mêmes personnes, mêmes compteurs, sans doublon)" do
    anne = member(acme, "Anne Martin")
    paul = member(acme, "Paul Durand", department: "Atelier")
    with_tenant(acme) do
      create(:employee_presence, site: hall, user: anne, arrived_at: 2.hours.ago)
      create(:employee_presence, site: hall, user: paul, arrived_at: 1.hour.ago)
    end
    before = roster.map(&:visitor_name).sort
    people_before = roster.sum(&:people)

    described_class.new.copy_known_employees!

    expect(with_tenant(acme) { SiteStaff.all.map { |s| [ s.name, s.department, s.user_id ] }.sort })
      .to eq([ [ "Anne Martin", "Logistique", anne.id ], [ "Paul Durand", "Atelier", paul.id ] ])
    expect(roster.map(&:visitor_name).sort).to eq(before)
    expect(roster.sum(&:people)).to eq(people_before)
  end

  it "garde sur la liste l'employé connu après l'échéance de sa présence ; ignore comptes inactifs, partis de l'entité et autres entités" do
    anne = member(acme, "Anne Martin")
    gone = member(acme, "Ancien Compte", active: false)
    left = member(acme, "Ex Membre")
    gina = member(globex, "Gina Globex")
    with_tenant(acme) do
      [ anne, gone, left ].each { |user| create(:employee_presence, site: hall, user: user, arrived_at: 3.days.ago, left_at: 3.days.ago + 8.hours) }
      RoleAssignment.where(user: left).delete_all
    end
    with_tenant(globex) { create(:employee_presence, site: hall, user: gina, arrived_at: 3.days.ago) }
    expect(roster.map(&:visitor_name)).to eq([])

    described_class.new.copy_known_employees!
    described_class.new.copy_known_employees! # rejouable, sans doublon

    expect(roster.map(&:visitor_name)).to eq([ "Anne Martin" ])
    expect(with_tenant(globex) { SiteStaff.pluck(:name) }).to eq([ "Gina Globex" ])
    expect(with_tenant(acme) { SiteStaff.count }).to eq(1)
  end
end
