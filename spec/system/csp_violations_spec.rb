# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-02 (CSP stricte), SECU-07. La politique de sécurité du contenu est IMPOSÉE par le serveur de
# test (pas en simple rapport) ; un robot parcourt chaque vue du back-office, le kiosque et le lien visiteur, et relève
# toute violation signalée par le navigateur (événement securitypolicyviolation), y compris un style en ligne refusé
# depuis le retrait de 'unsafe-inline' (lot 3, B14). Contrôle négatif : une violation provoquée est bien relevée.
RSpec.describe "CSP imposée : aucune violation sur les vues (SECU-02)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  # Vues parcourues : BackOfficeViews::ALL (spec/support/back_office_views.rb), comparée au routeur par
  # spec/accessibility/back_office_views_spec.rb.
  let(:routes) { BackOfficeViews::ALL }

  COLLECTOR = <<~JS # rubocop:disable RSpec/LeakyConstantDeclaration
    window.__csp = [];
    document.addEventListener('securitypolicyviolation', (e) =>
      window.__csp.push(`${e.violatedDirective} ${e.blockedURI || 'inline'} @ ${location.pathname}${location.hash}`));
  JS

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    page.driver.with_playwright_page { |pw| pw.context.add_init_script(script: COLLECTOR) }
  end

  def violations = page.evaluate_script("window.__csp || []")

  def settle(selector = "main, [data-testid=kiosk-screen], [data-testid=tenant-name]")
    expect(page).to have_css(selector, wait: 10)
    sleep 0.3 # styles et requêtes différés de la vue
  end

  it "parcourt toutes les vues du back-office sans violation" do
    site
    sign_in_through_ui("b.keller")
    found = routes.each_with_index.flat_map do |route, index|
      # Chargement complet (paramètre neutre), puis l'aide « ? » de l'écran ouverte (ADR-0027, étape 3) : la vue et son
      # panneau d'aide sont tous deux contrôlés ; l'accueil montre aussi les premiers pas.
      visit "/app?ecran=#{index}#{route == '/' ? '' : "#" + route}"
      settle
      find("[data-testid='help-toggle']").click
      expect(page).to have_css("[data-testid='help-panel']")
      settle
      violations
    end
    expect(page).to have_css("[data-testid='help-panel']")
    expect(found).to eq([])
  end

  # V2 point 15 : éditeurs riches de la fiche du site et onglet « Textes » du Studio, saisie en
  # gras, aperçu dans la tablette simulée (HTML du rendu serveur en v-html dans l'iframe du jumeau) : aucune violation.
  it "fiche du site et onglet Textes du Studio (éditeurs riches, jumeau) sans violation" do
    site
    sign_in_through_ui("b.keller")
    visit "/app?ecran=rt#/admin/sites/#{site.public_id}"
    settle
    type_rich("welcome", [ :control, "b" ], "Bienvenue", [ :control, "b" ])
    type_rich("entrance_waiting_0", "Salon ", [ :control, "b" ], "B")
    site_page = violations
    visit "/app?ecran=rt2#/admin/studio"
    expect(page).to have_css(".studio-kiosks", wait: 15)
    within(".studio-tabs") { click_button "Textes" }
    type_rich("site_text_welcome", "Bonjour ", [ :control, "b" ], "et bienvenue")
    within_frame(find("iframe.tablet-twin__screen", wait: 10)) do
      expect(page).to have_css("[data-testid='welcome'] strong", text: "et bienvenue", wait: 15)
    end
    settle
    expect(site_page + violations).to eq([])
  end

  # V2 point 16 (revue pi-m1) : l'écran de réconciliation de l'import PDF ouvert, pages dessinées, zone « à vérifier »
  # encadrée par « Voir » (SVG), et le PDF repris dans l'éditeur de droite : aucune violation.
  it "ouvre l'import PDF (réconciliation, zone « Voir ») sans violation" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/new"
    settle
    page.driver.with_playwright_page do |pw|
      chooser = pw.expect_file_chooser { find("[data-testid=rt-import-pdf]", match: :first).click }
      chooser.set_files(Rails.root.join("spec/fixtures/pdf_import/04_tableau_sans_traits.pdf").to_s)
    end
    within("[data-testid=pdf-zones]", wait: 20) { click_button "Voir", match: :first }
    expect(page).to have_css(".pdf-import__zone rect")
    settle("[data-testid=pdf-import]")
    expect(violations).to eq([])
  end

  it "parcourt le kiosque et le lien visiteur sans violation, et relève une violation provoquée" do
    activate_kiosk(create(:kiosk, site: site))
    settle
    find("[data-action=unannounced]").click
    settle
    kiosk = violations
    visit_record = with_tenant(acme) do
      type = VisitorType.find_by!(key: "contractor")
      type.update!(questionnaire: true, document_requests: [ { "key" => "assurance", "label_i18n" => { "fr" => "Attestation" }, "required" => true } ])
      create(:visit, site: site, visitor_type: type)
    end
    # Une page par finalité du lien visiteur (VisitLink::PURPOSES : signer, questionnaire VIS-13, annuler, accord SMS NOT-07).
    guest = VisitLink::PURPOSES.flat_map do |purpose|
      _, token = with_tenant(acme) { VisitLink.issue!(visit: visit_record, purpose: purpose) }
      visit "/visit/#{token}"
      settle
      violations
    end
    # Page publique du texte de confidentialité de l'entité (RGPD-03), citée par l'invitation.
    visit "/visit/privacy/#{acme.public_id}?locale=de"
    settle("[data-testid=privacy-page]")
    guest += violations
    page.execute_script("const s = document.createElement('style'); s.textContent = 'body{}'; document.head.appendChild(s);")
    expect(page).to have_css("body") # laisse le navigateur émettre l'événement
    expect([ kiosk, guest ]).to eq([ [], [] ])
    expect(violations.join).to include("style-src")
  end
end
