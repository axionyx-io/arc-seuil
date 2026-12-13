# frozen_string_literal: true

require "rails_helper"

# Matrice des droits du CDC §4.1, ligne par ligne, pour chaque rôle intégré (ADR-0008).
RSpec.describe "Matrice des droits (CDC §4.1)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:users) do
    Role::BUILT_IN.to_h do |key|
      user = create(:user, login: "#{key}.acme")
      with_tenant(acme) { create(:role_assignment, user: user, role: Role.built_in.find_by(key: key)) }
      [ key, user ]
    end
  end
  let(:contexts) { users.transform_values { |u| AuthContext.new(u, acme) } }
  let(:host) { users["host"] }
  let(:own_visit) { with_tenant(acme) { create(:visit, host_user: host) } }
  let(:other_visit) { with_tenant(acme) { create(:visit, host_user: users["reception"]) } }

  # action => [admin, réception, sécurité, hôte]
  matrix = {
    "Paramétrer sites, kiosques, champs, règlements" => [ ->(c) { KioskPolicy.new(c, Kiosk.new).update? }, true, false, false, false ],
    "Gérer les rôles" => [ ->(c) { RoleAssignmentPolicy.new(c, RoleAssignment.new).create? }, true, false, false, false ],
    "Consulter le journal d'audit" => [ ->(c) { AuditEventPolicy.new(c, AuditEvent.new).index? }, true, false, true, false ],
    "Voir le registre de toutes les visites" => [ ->(c) { VisitPolicy.new(c, :other).show? }, true, true, true, false ],
    "Voir ses propres visites" => [ ->(c) { VisitPolicy.new(c, :own).show? }, true, true, true, true ],
    "Pré-enregistrer pour tout hôte" => [ ->(c) { VisitPolicy.new(c, :other).create? }, true, true, false, false ],
    "Pré-enregistrer pour soi" => [ ->(c) { VisitPolicy.new(c, :own).create? }, true, true, false, true ],
    "Émettre ou révoquer un badge" => [ ->(c) { CheckInPolicy.new(c, CheckIn.new).badge? }, true, true, false, false ],
    "Voir qui est sur site" => [ ->(c) { CheckInPolicy.new(c, CheckIn.new).index? }, true, true, true, true ],
    "Lancer une évacuation, faire l'appel" => [ ->(c) { EvacuationPolicy.new(c, Evacuation.new).create? }, true, true, true, false ],
    "Gérer la liste de surveillance" => [ ->(c) { WatchlistEntryPolicy.new(c, WatchlistEntry.new).update? }, true, false, true, false ],
    "Exporter toutes les données" => [ ->(c) { VisitPolicy.new(c, :other).export? }, true, false, false, false ],
    "Exporter les présents" => [ ->(c) { CheckInPolicy.new(c, CheckIn.new).export? }, true, true, false, false ],
    "Exporter la liste d'urgence" => [ ->(c) { EvacuationPolicy.new(c, Evacuation.new).export? }, true, false, true, false ],
    "Voir les statistiques" => [ ->(c) { TenantPolicy.new(c, c.tenant).stats? }, true, false, false, false ]
  }

  matrix.each do |label, (check, *expected)|
    it "#{label} : admin=#{expected[0]} réception=#{expected[1]} sécurité=#{expected[2]} hôte=#{expected[3]}" do
      visit_based = label.include?("visites") || label.include?("Pré-enregistrer") || label.include?("Exporter toutes")
      actual = with_tenant(acme) do
        %w[admin reception security host].map do |role|
          context = contexts[role]
          if visit_based
            # :own / :other sont remplacés par de vraies visites pour VisitPolicy
            visit = label.include?("soi") || label.include?("propres") ? own_visit : other_visit
            policy_for(label, context, visit)
          else
            check.call(context)
          end
        end
      end
      expect(actual).to eq(expected), "#{label} : attendu #{expected.inspect}, obtenu #{actual.inspect}"
    end
  end

  def policy_for(label, context, visit)
    policy = VisitPolicy.new(context, visit)
    return policy.export? if label.include?("Exporter")
    return policy.create? if label.include?("Pré-enregistrer")

    policy.show?
  end

  it "ne donne aucun droit sans entité ni à un utilisateur sans rôle" do
    stranger = AuthContext.new(create(:user), acme)
    expect(stranger.permissions).to be_empty
    expect(VisitPolicy.new(stranger, own_visit).show?).to be(false)
    expect(AuthContext.new(host, nil).permissions).to be_empty
  end

  it "restreint les portées : l'hôte ne voit que ses visites et ses visiteurs" do
    own_visit
    other_visit
    with_tenant(acme) do
      expect(VisitPolicy::Scope.new(contexts["host"], Visit).resolve).to eq([ own_visit ])
      expect(VisitPolicy::Scope.new(contexts["reception"], Visit).resolve.count).to eq(2)
      expect(WatchlistEntryPolicy::Scope.new(contexts["reception"], WatchlistEntry).resolve).to be_empty
      expect(AuditEventPolicy::Scope.new(contexts["host"], AuditEvent).resolve).to be_empty
    end
  end

  # VIS-10, ADR-0024 : carnet global en lecture pour la réception seulement.
  it "ouvre le carnet personnel d'un hôte à la seule réception ; admin = carnet partagé ; sécurité = rien" do
    with_tenant(acme) do
      personal = create(:visitor, owner_user: host)
      shared = create(:visitor, owner_user: nil)
      visible = %w[admin reception security host].to_h do |role|
        ids = VisitorPolicy::Scope.new(contexts[role], Visitor).resolve.pluck(:id)
        [ role, [ ids.include?(personal.id), ids.include?(shared.id) ] ]
      end
      expect(visible).to eq("admin" => [ false, true ], "reception" => [ true, true ], "security" => [ false, false ],
                            "host" => [ true, false ])
      expect(%w[admin reception security host].map { |r| VisitorPolicy.new(contexts[r], Visitor).index? }).to eq([ true, true, false, true ])
    end
  end
end
