# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-03, KIO-09 (contredite par la V2), V2-3, V2-4. Remplace « pré-annoncé par recherche de nom
# masquée » (Axionyx 02/12 : « toute la notion de rechercher par nom et prénom doit être remplacée par adresse e-mail ») : le
# visiteur attendu est retrouvé par son adresse EXACTE ; avant « C'est bien moi », la borne ne montre que « Marie C. ? »
# (ni nom complet, ni entreprise, ni hôte : décision d'Axionyx de 22h00) ; un QR inconnu est refusé ; aucun champ de nom.
RSpec.describe "Kiosque : pré-annoncé retrouvé par e-mail (KIO-03, V2-3)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    with_tenant(acme) do
      VisitorType.install_defaults!
      visit = create(:visit, site: site, scheduled_at: Time.current, host_user: create(:user, name: "David Favre"),
                             visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA",
                                                                    email: "marie@radium.example"))
    end
  end

  it "trouve le visiteur par son e-mail, n'affiche que « Marie C. ? » avant confirmation, et refuse un QR inconnu" do
    activate_kiosk(create(:kiosk, site: site))
    click_button "J'ai un rendez-vous"
    page.execute_script("window.dispatchEvent(new CustomEvent('seuil:qr', { detail: 'pas-un-qr' }))")
    expect(page).to have_css("[data-testid='qr-message']", text: "n'est pas reconnu")
    expect(page).to have_no_field("Ou tapez votre nom (3 lettres au moins)")
    identify_by_email("marie@radium.example")
    within("[data-testid='identity-confirm']") do
      expect(page).to have_text("Marie C. ?")
      expect(page).to have_no_content("Curie").and have_no_content("Radium").and have_no_content("David Favre")
    end
    confirm_identity!
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
  end
end
