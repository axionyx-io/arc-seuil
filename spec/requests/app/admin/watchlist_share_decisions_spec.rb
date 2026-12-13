# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-04 (liste partagée entre les entités d'un même site), décisions d'Axionyx du 16/11 19h21
# (docs/securite/conformite.md) : (1) activer ou couper le partage exige settings.manage ET watchlist.manage ; (2) le
# partage ne signale que les personnes interdites, jamais les VIP de l'entité voisine, qui restent signalés chez elle.
# Contre-épreuve : sur 5ee848c0, un rôle « réglages » active le partage et un VIP de Globex est signalé à Acme.
RSpec.describe "Liste partagée : décisions d'Axionyx (SEC-04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  def share!(tenant, value = true) = hall.site_tenant_for(tenant).update_settings!(shared_watchlist: value)
  def shared?(tenant) = hall.site_tenant_for(tenant).reload.site_settings.shared_watchlist
  def acme_alerts = with_tenant(acme) { WatchlistAlert.order(:id).to_a }

  def arrive!(first_name, last_name)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: { first_name: first_name, last_name: last_name } }
    expect(response).to have_http_status(:created)
  end

  describe "droit d'activer le partage" do
    # Rôle personnalisé « réglages » : settings.manage sans watchlist.manage, attribué à d.favre (hôte de l'annuaire).
    before do
      with_tenant(acme) do
        role = create(:role, tenant: acme, key: "reglages", permissions: [ Seuil::Permissions::SETTINGS_MANAGE ])
        create(:role_assignment, user: create(:user, login: "d.favre", name: "David Favre"), role: role, source: "manual")
      end
    end

    def patch_settings(settings) = patch("/app/admin/sites/#{hall.public_id}", params: { settings: settings }, as: :json)

    it "refuse d'activer ou de couper le partage sans watchlist.manage (403), sans rien changer" do
      sign_in("d.favre")
      patch_settings(shared_watchlist: true, expected_only: true)
      expect(response).to have_http_status(:forbidden)
      expect(shared?(acme)).to be(false)
      expect(hall.site_tenant_for(acme).reload.site_settings.expected_only).to be(false) # tout le formulaire est refusé
      share!(acme)
      patch_settings(shared_watchlist: false)
      expect(response).to have_http_status(:forbidden)
      expect(shared?(acme)).to be(true)
    end

    it "laisse enregistrer les autres réglages quand le formulaire renvoie le partage inchangé" do
      sign_in("d.favre")
      patch_settings(shared_watchlist: false, expected_only: true)
      expect(response).to have_http_status(:ok)
      expect(hall.site_tenant_for(acme).reload.site_settings.expected_only).to be(true)
    end

    it "laisse l'administrateur (settings.manage ET watchlist.manage) activer le partage" do
      sign_in("b.keller")
      patch_settings(shared_watchlist: true)
      expect(response).to have_http_status(:ok)
      expect(shared?(acme)).to be(true)
    end
  end

  describe "ce que le partage signale" do
    before do
      share!(acme)
      share!(globex)
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    end

    it "ne signale jamais à Acme un VIP de Globex" do
      with_tenant(globex) { create(:watchlist_entry, first_name: "Albert", last_name: "Einstein", company: nil, kind: "vip", reason: "VIP Globex") }
      arrive!("Albert", "Einstein")
      expect(acme_alerts).to be_empty
    end

    it "signale à Acme une personne interdite chez Globex, et seulement l'interdiction quand Globex a aussi un VIP du même nom" do
      with_tenant(globex) do
        create(:watchlist_entry, first_name: "Marie", last_name: "Curie", company: nil, kind: "banned", reason: "Interdite")
        create(:watchlist_entry, first_name: "Marie", last_name: "Curie", company: nil, kind: "vip", reason: "VIP")
      end
      arrive!("Marie", "Curie")
      expect(acme_alerts.map { |a| [ a.entry_kind, a.shared_source_tenant_id ] }).to eq([ [ "banned", globex.id ] ])
    end

    it "garde les VIP visibles et signalés dans leur propre entité" do
      with_tenant(acme) do
        create(:watchlist_entry, first_name: "Albert", last_name: "Einstein", company: nil, kind: "vip", reason: "VIP Acme")
      end
      arrive!("Albert", "Einstein")
      expect(acme_alerts.map { |a| [ a.entry_kind, a.shared_source_tenant_id ] }).to eq([ [ "vip", nil ] ])
    end
  end
end
