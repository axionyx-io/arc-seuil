# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-09, INT-01, ADM-10 (ordre d'Axionyx du 28/11, lot C) : l'écran Rôles (et le
# journal) montraient un groupe de l'annuaire en nom distinctif brut (« cn=…,ou=…,dc=… »). Le groupe se lit par son nom
# (échappements LDAP décodés : « \, », « \2C », octets UTF-8), dans sa casse D'ORIGINE (DN tel que saisi ; la clé de
# comparaison reste en minuscules), le DN complet dans l'infobulle. Décision d'Axionyx du 28/11 12h33 (option b) : le
# DN se choisit dans la liste des groupes DÉJÀ CONNUS de l'entité (ses correspondances, les groupes de ses attributions),
# ou se saisit librement ; aucune lecture de l'annuaire. Attribution et anti-élévation inchangées
# (RoleAdministration#map_group!).
RSpec.describe "Rôles : groupes de l'annuaire nommés (ADM-09)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  def add_mapping(dn)
    within("[data-testid='mapping-form']") do
      fill_in "Nom distinctif du groupe (DN)", with: dn
      select "Réceptionniste", from: "Rôle"
      click_button "Ajouter"
    end
    expect(page).to have_css("[role='status']")
  end

  it "liste les correspondances par nom, casse d'origine, DN en infobulle ; une saisie en DN échappé est nommée et enregistrée" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Rôles" }
    list = find("[data-testid='mapping-list']")
    expect(list).to have_css("[data-testid='group-name'][title='cn=Seuil-Admins,ou=groups,dc=acme,dc=example']", text: "Seuil-Admins")
    add_mapping("CN=Accueil\\2C Lausanne,OU=Groupes,DC=acme,DC=example")
    added = list.find("[data-testid='group-name']", text: "Accueil, Lausanne")
    expect(added[:title]).to eq("CN=Accueil\\2C Lausanne,OU=Groupes,DC=acme,DC=example")
    expect(list.text).not_to match(/cn=|ou=|dc=/i)
    expect(with_tenant(acme) { GroupRoleMapping.exists?(group_dn: "cn=accueil\\2c lausanne,ou=groupes,dc=acme,dc=example") }).to be(true)
  end

  it "propose les groupes déjà connus de l'entité (nom, DN) ; en choisir un crée la correspondance" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Rôles" }
    options = all("datalist#known-groups option", visible: :all)
    expect(options.map(&:value)).to include("cn=Seuil-Security,ou=groups,dc=acme,dc=example")
    expect(options.find { |o| o.value == "cn=Seuil-Security,ou=groups,dc=acme,dc=example" }[:label]).to eq("Seuil-Security")
    expect(find_field("Nom distinctif du groupe (DN)")[:list]).to eq("known-groups") # saisie libre ou choix dans la liste
    add_mapping("cn=Seuil-Security,ou=groups,dc=acme,dc=example")
    expect(find("[data-testid='mapping-list']")).to have_css("[data-testid='group-name']", text: "Seuil-Security", count: 2)
  end

  it "nomme le groupe d'une attribution reçue par l'annuaire et dans le journal, casse d'origine, sans DN brut" do
    Capybara.using_session(:poste_securite) do # le membre de Seuil-Security reçoit son rôle par son groupe
      sign_in_through_ui("c.rossi")
      expect(page).to have_css("nav.sidebar", text: "Liste de surveillance")
    end
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Rôles" }
    add_mapping("cn=S\\C3\\A9curit\\C3\\A9 Nuit,ou=groups,dc=acme,dc=example")
    row = find("tr[data-login='c.rossi']")
    expect(row).to have_css("[data-testid='group-name'][title='cn=Seuil-Security,ou=groups,dc=acme,dc=example']", text: "Seuil-Security")
    expect(row.text).not_to match(/cn=|dc=/i)
    within("nav.sidebar") { click_link "Journal" }
    expect(page).to have_css("tbody", text: "Sécurité Nuit")
    expect(find("tbody").text).not_to include("cn=")
  end
end
