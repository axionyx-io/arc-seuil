# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : CDC §7.5 (ergonomie et accessibilité, WCAG 2.1 AA ; plan du lot 3, B15). Contrôle axe-core
# (aucune violation sérieuse ni critique, spec/support/accessibility.rb) sur chaque vue du back-office, vues de détail
# et de création comprises, l'urgence en cours, l'appel nominal et le lien visiteur, avec les données de démonstration
# (listes et formulaires remplis), sur iPad paysage et sur téléphone (390 px). Les écrans du kiosque sont contrôlés
# dans leur parcours réel (spec/system/kiosk/ipad_journey_spec.rb, FR/DE/EN, paysage et portrait). INT-11 et VIS-15 :
# panneau des invitations Outlook rempli.
RSpec.describe "Accessibilité WCAG 2.1 AA (§7.5)", type: :system do
  # Vues : BackOfficeViews::ALL, fiches de détail : BackOfficeViews::DETAILS (spec/support/back_office_views.rb), liste
  # comparée au routeur par spec/accessibility/back_office_views_spec.rb.

  let(:acme) { Tenant.find_by!(slug: "acme") }
  let(:site) { Site.find_by!(name: "Acme SA — siège") }

  before { Seuil::Seeds::Demo.new.run }

  def settle
    expect(page).to have_css("main", wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
  end

  def open_view(route)
    visit "/app#{route == '/' ? '' : "##{route}"}"
    settle
  end

  # Toutes les vues, puis la fiche de détail de chaque liste qui en a ; rend le nombre de vues contrôlées.
  def sweep_back_office(device)
    checked = 0
    BackOfficeViews::ALL.each do |route|
      open_view(route)
      expect_accessible("#{device} #{route}")
      checked += 1
      next unless (prefix = BackOfficeViews::DETAILS[route])

      find("main a[href^='#{prefix}']:not([href$='/new'])", match: :first).click
      settle
      expect(page).to have_current_path(/#{Regexp.escape(prefix)}(?!new)/, url: true)
      expect_accessible("#{device} #{route}/:id")
      checked += 1
    end
    checked
  end

  { "ipad" => :ipad_landscape, "mobile" => :mobile }.each do |device, driver|
    it "back-office sur #{device} : aucune violation sérieuse ni critique, sur chaque vue et chaque fiche" do
      driven_by driver
      sign_in_through_ui("b.keller")
      expect(sweep_back_office(device)).to eq(BackOfficeViews::ALL.size + BackOfficeViews::DETAILS.size) # 28 vues + 4 fiches
    end
  end

  # Revue de code du 14/11 15h08 (LOW-2) : le panneau des invitations Outlook reçues (INT-11, VIS-15) n'apparaît que rempli ;
  # contrôlé avec une proposition authentifiée et une autre qui ne l'est pas (avertissement affiché).
  { "ipad" => :ipad_landscape, "mobile" => :mobile }.each do |device, driver|
    it "écran Visites sur #{device} avec des invitations Outlook à confirmer : aucune violation sérieuse ni critique" do
      driven_by driver
      host = User.find_by!(login: "b.keller")
      ActsAsTenant.with_tenant(acme) do
        create(:inbound_invitation, host_user: host, sender_authenticated: true)
        create(:inbound_invitation, host_user: host, sender_authenticated: false, subject: "Audit fournisseur")
      end
      sign_in_through_ui("b.keller")
      open_view("/visits")
      expect(page).to have_css("[data-testid='invitations'] [data-testid='invitation']", count: 2, wait: 10)
      expect(page).to have_css("[data-testid='unauthenticated']")
      expect_accessible("#{device} /visits (invitations Outlook à confirmer)")
    end
  end

  it "urgence en cours et appel nominal (téléphone) : aucune violation sérieuse ni critique" do
    driven_by :mobile
    evacuation = ActsAsTenant.with_tenant(acme) { create(:evacuation, site: site, drill: true) }
    sign_in_through_ui("b.keller")
    open_view("/emergency")
    expect(page).to have_css("[data-testid='banner-drill']")
    expect_accessible("mobile /emergency (exercice en cours)")
    open_view("/evacuations/#{evacuation.public_id}/roll-call")
    expect(page).to have_css("[data-testid='roll-call-counters']", wait: 10)
    expect_accessible("mobile /evacuations/:id/roll-call")
  end

  # Une page par finalité du lien (VisitLink::PURPOSES : signer, questionnaire VIS-13 avec document demandé, annuler, accord SMS NOT-07) ;
  # chaque page montre son contenu propre (pas une page vide).
  GUEST_CONTENT = { "sign" => "[data-testid=sign-form]", "questionnaire" => "[data-testid=questionnaire-form] input[type=file]",
                    "cancel" => "form input[type=checkbox]", "sms" => "[data-testid=sms-form] input[type=tel]" }.freeze # rubocop:disable RSpec/LeakyConstantDeclaration

  it "lien visiteur (/visit/:token) : aucune violation sérieuse ni critique, pour chaque finalité, sur iPad et téléphone" do
    participation = ActsAsTenant.with_tenant(acme) do
      VisitVisitor.joins(:visit).where(visits: { site_id: site.id, status: "expected" }).order("visits.scheduled_at").first!.tap do |p|
        p.visit.visitor_type.update!(questionnaire: true, document_requests: [
          { "key" => "assurance", "label_i18n" => { "fr" => "Attestation d'assurance" }, "required" => true }
        ])
      end
    end
    expect(GUEST_CONTENT.keys).to match_array(VisitLink::PURPOSES)
    VisitLink::PURPOSES.each do |purpose|
      token = ActsAsTenant.with_tenant(acme) { VisitLink.issue!(visit: participation.visit, visitor: participation.visitor, purpose: purpose, uses: 5).last }
      %i[ipad_landscape mobile].each do |driver|
        driven_by driver
        visit "/visit/#{token}"
        expect(page).to have_css("[data-testid=tenant-name]", wait: 15)
        expect(page).to have_css(GUEST_CONTENT.fetch(purpose), match: :first)
        page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
        expect_accessible("#{driver} /visit/:token (#{purpose})")
      end
    end
  end

  # Aperçu d'une copie ou d'un modèle : choix dans le panneau, « Voir ce qui changera », puis liste des changements
  # (ou « rien à copier »).
  def preview_in(panel, changes)
    within("[data-testid='#{panel}']") do
      yield
      click_button "Voir ce qui changera"
    end
    expect(page).to have_css("[data-testid='#{changes}'], [data-testid='#{panel}'] p.muted", wait: 15)
  end

  # Panneaux ouverts sur place (LOW de la revue d'accessibilité du lot 4) : rapport post-évacuation (URG-06), aperçu de la copie
  # d'un site (ADM-15), règle de parcours en cours d'édition (ADM-14), aperçu d'un modèle appliqué (ADM-15).
  it "panneaux ouverts sur place : rapport d'évacuation, aperçu de copie, règle de parcours, modèle appliqué (iPad)" do
    driven_by :ipad_landscape
    context = AuthContext.new(User.find_by!(login: "b.keller"), acme)
    evacuation, = CrossTenant::Emergency.start!(site, context, drill: true)
    CrossTenant::Emergency.end!(evacuation, context)
    sign_in_through_ui("b.keller")
    open_view("/emergency")
    expect(page).to have_css("[data-testid='evacuation-report']", wait: 15)
    expect_accessible("ipad /emergency (rapport URG-06)")

    open_view("/admin/sites/#{site.public_id}")
    preview_in("site-copy", "copy-changes") { find("input[type=checkbox]", match: :first).check }
    expect_accessible("ipad /admin/sites/:id (aperçu de copie ADM-15)")

    type = ActsAsTenant.with_tenant(acme) { VisitorType.find_by!(key: "contractor") }
    ActsAsTenant.with_tenant(acme) { create(:form_field, visitor_type: type, key: "accompagne", kind: "boolean") }
    open_studio_journey("Intervenant")
    choose_station("Formulaire")
    add_journey_step("Aiguillage (selon une réponse)")
    expect(page).to have_css("[data-testid='journey-inspector'] select", minimum: 2)
    expect_accessible("ipad /admin/studio (aiguillage ADM-14)")

    open_view("/admin/visitor_types/#{type.public_id}")
    preview_in("apply-template", "template-changes") { select "Visiteur", from: "Modèle" }
    expect_accessible("ipad /admin/visitor_types/:id (modèle appliqué ADM-15)")
  end

  # V2 point 15 : fiche du site avec ses éditeurs riches (accueil, au revoir, consignes, lieu
  # d'attente, consigne de badge, lieu d'attente de chaque entrée) et onglet « Textes » du Studio, un texte en gras saisi.
  %i[ipad_landscape mobile].each do |device|
    it "éditeurs riches de la fiche du site et onglet Textes du Studio sur #{device} : aucune violation sérieuse ni critique" do
      driven_by device
      sign_in_through_ui("b.keller")
      open_view("/admin/sites/#{site.public_id}")
      expect(page).to have_css("[data-testid='rich-welcome'] .ProseMirror", wait: 15)
      type_rich("instructions", [ :control, "b" ], "Badge", [ :control, "b" ], " visible")
      expect_accessible("#{device} /admin/sites/:id (éditeurs riches, V2 point 15)")
      # Thème sombre (revue rk-m1 du 08/12) : mêmes onglets de langue, mêmes états, encres du thème sombre.
      page.execute_script("document.documentElement.dataset.theme = 'dark'")
      expect_accessible("#{device} /admin/sites/:id (éditeurs riches, thème sombre)")
      page.execute_script("document.documentElement.dataset.theme = 'light'")
      visit "/app#/admin/studio"
      expect(page).to have_css(".studio-kiosks", wait: 15)
      within(".studio-tabs") { click_button "Textes" }
      expect(page).to have_css("[data-testid='rich-site_text_welcome'] .ProseMirror", wait: 15)
      type_rich("site_text_welcome", "Bienvenue ", [ :control, "b" ], "au siège")
      page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
      expect_accessible("#{device} /admin/studio onglet Textes (V2 point 15)")
    end
  end

  it "relève une violation provoquée (contrôle négatif : axe tourne réellement dans la page)" do
    driven_by :ipad_landscape
    sign_in_through_ui("b.keller")
    open_view("/registry")
    page.execute_script("const i = document.createElement('img'); i.src = '/favicon.ico'; document.querySelector('main').appendChild(i);")
    expect(axe_violations.map { |v| [ v[:id], v[:impact] ] }).to include([ "image-alt", "critical" ])
  end
end
