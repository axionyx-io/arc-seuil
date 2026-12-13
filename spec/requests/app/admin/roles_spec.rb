# frozen_string_literal: true

require "rails_helper"

# ADM-09 : rôles par entité, attribution individuelle ou par groupe AD ; garde-fous (pas d'élévation, pas de
# modification de ses propres rôles, jamais d'entité sans administrateur) ; effet immédiat sur les connexions.
RSpec.describe "Administration des rôles (ADM-09)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:actions) { -> { CrossTenant::AuditTrail.events_for(acme).map(&:action) } }

  before { map_groups!(acme) }

  def create_role(permissions, key: "accueil_etendu")
    post "/app/admin/roles", params: { role: { key: key, name_i18n: { fr: "Accueil étendu" }, permissions: permissions } }, as: :json
  end

  it "liste les rôles intégrés, les attributions et le catalogue ; refusé à la réception" do
    sign_in("b.keller")
    get "/app/admin/roles", as: :json
    body = response.parsed_body
    expect(body["roles"].pluck("key")).to include("admin", "reception", "security", "host")
    expect(body["roles"].find { |r| r["key"] == "admin" }["built_in"]).to be(true)
    expect(body["permissions"]).to include("roles.manage", "watchlist.manage")
    expect(body["assignments"].map { |a| a.dig("user", "login") }).to include("b.keller")
    delete "/app/session"
    sign_in("a.martin")
    get "/app/admin/roles", as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it "crée un rôle personnalisé avec ses propres permissions seulement (pas d'élévation, catalogue fermé)" do
    sign_in("b.keller")
    create_role(%w[visits.read_all presence.read_all])
    expect(response).to have_http_status(:created)
    create_role(%w[tout.faire], key: "inconnu")
    expect(response.parsed_body).to include("reason" => "unknown_permission")
    patch "/app/admin/roles/admin", params: { role: { permissions: %w[visits.read_own] } }, as: :json
    expect(response.parsed_body).to include("reason" => "built_in")
    expect(actions.call).to include("role.created")
  end

  it "n'élève jamais : un gestionnaire des rôles sans droits complets n'attribue ni ne donne à un groupe un rôle plus large (G5 PC1)" do
    manager = create(:user, login: "z.gestion", name: "Gestionnaire")
    accomplice = create(:user, login: "z.complice", name: "Complice")
    with_tenant(acme) do
      limited = create(:role, tenant: acme, key: "gestion", permissions: %w[roles.manage settings.manage])
      create(:role_assignment, user: manager, role: limited)
      admin = RoleAdministration.new(AuthContext.new(manager, acme))
      expect { admin.assign!(accomplice, admin.find_role!("admin")) }.to raise_error(RoleAdministration::Refused, "elevation")
      expect { admin.map_group!("cn=ses-amis,ou=groups,dc=acme,dc=example", admin.find_role!("admin")) }
        .to raise_error(RoleAdministration::Refused, "elevation")
      expect { admin.assign!(accomplice, admin.find_role!("host")) }.to raise_error(RoleAdministration::Refused, "elevation")
      create(:role, tenant: acme, key: "parametrage", permissions: %w[settings.manage])
      expect { admin.assign!(accomplice, admin.find_role!("parametrage")) }.not_to raise_error # rien de plus que ses droits
    end
  end

  it "sépare les rôles : un gestionnaire des rôles ne lit jamais les carnets, même avec le rôle Réception (ADR-0024)" do
    other_admin = create(:user, login: "z.admin2", name: "Autre administrateur")
    with_tenant(acme) do
      create(:role_assignment, user: other_admin, role: Role.built_in.find_by!(key: "admin"))
      create(:role_assignment, user: other_admin, role: Role.built_in.find_by!(key: "reception")) # par collusion
    end
    context = AuthContext.new(other_admin, acme)
    expect(context.can?("roles.manage")).to be(true)
    expect(context.can?("visitors.read_all")).to be(false)
    expect(context.can?("visits.read_all")).to be(true)
  end

  it "répond le même 404 pour un compte inconnu ou désactivé (pas d'énumération)" do
    create(:user, login: "z.parti", name: "Parti", active: false)
    sign_in("b.keller")
    %w[z.parti z.inconnu].each do |login|
      post "/app/admin/role_assignments", params: { login: login, role: "host" }, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  it "attribue et retire un rôle à un compte, jamais à soi-même ni un rôle venu d'un groupe" do
    favre = create(:user, login: "d.favre", name: "David Favre")
    keller = sign_in("b.keller")
    create_role(%w[visits.read_all])
    post "/app/admin/role_assignments", params: { login: "d.favre", role: "accueil_etendu" }, as: :json
    expect(response).to have_http_status(:created)
    expect(AuthContext.new(favre, acme).can?("visits.read_all")).to be(true)
    post "/app/admin/role_assignments", params: { login: "b.keller", role: "security" }, as: :json
    expect(response.parsed_body).to include("reason" => "self")
    delete "/app/admin/users/#{keller.public_id}/roles/admin", as: :json
    expect(response.parsed_body).to include("reason" => "self")
    delete "/app/admin/users/#{favre.public_id}/roles/accueil_etendu", as: :json
    expect(response).to have_http_status(:no_content)
    expect(AuthContext.new(favre, acme).can?("visits.read_all")).to be(false)
    expect(actions.call).to include("role.granted", "role.revoked")
  end

  it "refuse de laisser l'entité sans administrateur actif (groupe retiré, rôle modifié ou supprimé)" do
    sign_in("b.keller")
    admins = with_tenant(acme) { GroupRoleMapping.find_by!(group_dn: "cn=Seuil-Admins,ou=groups,dc=acme,dc=example") }
    delete "/app/admin/group_role_mappings/#{admins.public_id}", as: :json
    expect(response.parsed_body).to include("reason" => "last_admin")
    expect(with_tenant(acme) { GroupRoleMapping.exists?(admins.id) }).to be(true)

    # Un second administrateur par un rôle personnalisé : le groupe peut alors être retiré, mais plus ce rôle-là.
    other = create(:user, login: "z.admin", name: "Second administrateur")
    create_role(%w[roles.manage settings.manage], key: "gestion")
    post "/app/admin/role_assignments", params: { login: "z.admin", role: "gestion" }, as: :json
    delete "/app/admin/group_role_mappings/#{admins.public_id}", as: :json
    expect(response).to have_http_status(:no_content)
    with_tenant(acme) do
      admin = RoleAdministration.new(AuthContext.new(other, acme))
      gestion = admin.find_role!("gestion")
      expect { admin.update_role!(gestion, permissions: %w[settings.manage]) }.to raise_error(RoleAdministration::Refused, "last_admin")
      expect(gestion.reload.permissions).to include("roles.manage") # retour arrière
      other.update!(active: false) # un compte désactivé ne compte pas comme administrateur
      expect(admin.send(:admin_remains?)).to be(false)
    end
  end

  it "retire tout de suite les attributions d'un groupe supprimé et ferme les connexions temps réel touchées" do
    favre = create(:user, login: "d.favre", name: "David Favre")
    sign_in("b.keller")
    create_role(%w[presence.read_all], key: "presents")
    post "/app/admin/group_role_mappings", params: { group_dn: "CN=Equipe-Accueil,OU=groups,DC=acme,DC=example", role: "presents" }, as: :json
    mapping = response.parsed_body
    expect(mapping["group_dn"]).to eq("cn=equipe-accueil,ou=groups,dc=acme,dc=example")
    role = Role.find_by!(tenant: acme, key: "presents")
    with_tenant(acme) { create(:role_assignment, user: favre, role: role, source: "ad_group", ad_group_dn: mapping["group_dn"]) }
    favre_session = Session.open!(favre).first.tap { |session| session.update!(tenant: acme) }
    connections = instance_double(ActionCable::RemoteConnections, where: double(disconnect: true))
    allow(ActionCable.server).to receive(:remote_connections).and_return(connections)
    delete "/app/admin/group_role_mappings/#{mapping["public_id"]}", as: :json
    expect(response).to have_http_status(:no_content)
    expect(AuthContext.new(favre, acme).can?("presence.read_all")).to be(false)
    expect(connections).to have_received(:where).with(current_session: favre_session)
    expect(actions.call).to include("group_mapping.created", "group_mapping.deleted")
  end
end
