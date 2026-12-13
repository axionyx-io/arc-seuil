# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Base+1 (Axionyx 07/12 14h07 ; mesure d'Axionyx sous WebKit, aperçu 4fa0bf8c, 07/12 14:07 UTC) : à 1440 px,
# le select de deux rangées en ligne de C mesurait 47 px contre 44 pour le bouton (centres à 1,5 px) : /visitors, import du
# carnet (#book-import-book + « Télécharger le modèle »), et fiche d'un type de visiteur (#preview-site + « Prévisualiser
# au kiosque »). La règle V2-12 (backoffice.css) donnait 44 px aux boutons mais laissait au select sa hauteur propre au
# moteur. Ici, la mesure de la passe Chromium (spec/support/field_button_measure.rb) est rejouée dans WebKit sur CHAQUE
# vue et CHAQUE fiche du back-office, FR/DE/EN, 1440 et 390 px, sans et avec erreur sous le champ : centres ≤ 1 px et
# hauteurs égales. Contrôle du réel du 07/12 17h49 : un 3e endroit, la rangée « Règles du parcours » d'un type qui a une
# règle (3 select + « Retirer ») ; un type de visiteur reçoit ici une règle, et CHAQUE fiche de type est mesurée.
# Exigences couvertes : V2-12 (CDC de la V2 point 12 E1, P2, P3), V2-14 (inspecteur de l'aiguillage du Studio).
RSpec.describe "Passe Safari (WebKit) : boutons alignés sur les champs de chaque rangée (V2-12)", :midday, :roles, :webkit,
               type: :system do
  let(:acme) { Tenant.find_by!(slug: "acme") }

  before do
    Seuil::Seeds::Demo.new.run
    ActsAsTenant.with_tenant(acme) do
      type = VisitorType.order(:id).last
      create(:form_field, visitor_type: type, key: "accompagne", kind: "boolean")
      # Assemblage V2 (E6) : les règles du parcours se règlent dans l'onglet Parcours du Studio (aiguillage), plus sur la
      # fiche du type ; le brouillon de parcours de ce type reçoit un aiguillage.
      rule = [ { "skip" => "policy", "field" => "accompagne", "equals" => true } ]
      JourneyVersion.draft_for(type).save_draft!(Journey::Legacy.document_for(%w[identity host form policy summary], rule))
    end
    driven_by :webkit_desktop
    map_groups!(acme)
  end

  def measure(label, results, totals)
    { 1440 => 900, 390 => 844 }.each do |width, height|
      page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: height }) }
      sleep 0.3
      [ false, true ].each do |inject|
        m = page.evaluate_script("#{FieldButtonMeasure::MEASURE_JS.strip}(#{inject})")
        key = "#{label} @#{width}#{' avec erreur' if inject}"
        totals[key] = m["pairs"]
        results[key] = m["bad"] if m["bad"].any?
      end
      page.execute_script("document.querySelectorAll('[data-robot-error]').forEach((e) => e.remove())")
    end
  end

  def settle
    expect(page).to have_css("main", wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
    sleep 0.2
  end

  it "back-office : chaque écran et chaque fiche, FR/DE/EN, 1440 et 390 px, avec et sans erreur" do
    results = {}
    totals = {}
    sign_in_through_ui("b.keller")
    settle
    %w[fr de en].each do |locale|
      BackOfficeViews::ALL.each_with_index do |route, index|
        visit "/app?locale=#{locale}&ecran=#{index}#{route == '/' ? '' : "##{route}"}"
        settle
        measure("#{locale} #{route}", results, totals)
      end
      BackOfficeViews::DETAILS.each do |list, prefix|
        visit "/app?locale=#{locale}##{list}"
        find("main a[href^='#{prefix}']:not([href$='/new'])", match: :first, wait: 15).click
        expect(page).to have_current_path(/#{Regexp.escape(prefix)}(?!new)/, url: true)
        settle
        measure("#{locale} fiche #{list}", results, totals)
      end
    end
    ActsAsTenant.with_tenant(acme) { VisitorType.order(:id).pluck(:public_id) }.each do |type|
      visit "/app?locale=fr#/admin/visitor_types/#{type}"
      settle
      measure("fr type #{type}", results, totals)
    end
    # 3e endroit du contrôle du réel du 07/12 (règle de parcours : select + « Retirer ») : depuis E6, l'inspecteur de
    # l'aiguillage dans l'onglet Parcours du Studio (CI d'assemblage 3e850720 : la rangée n'est plus sur la fiche du type).
    page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: 1440, height: 900 }) }
    open_studio_journey(ActsAsTenant.with_tenant(acme) { VisitorType.order(:id).last.name })
    choose_station("Aiguillage")
    expect(page).to have_css("[data-testid='journey-inspector'] .journeys-inspector__lane select", wait: 5)
    settle
    measure("fr studio aiguillage", results, totals)
    puts "\n[V2-12 WebKit] paires champ + bouton mesurées : #{totals.values.sum} sur #{totals.size} mesures"
    # Les deux rangées relevées le 07/12 sont bien dans ce que le robot a vu (sinon il serait aveugle à ce défaut).
    expect(totals.select { |k, n| k.start_with?("fr /visitors @1440") && n.positive? }).not_to be_empty
    expect(totals.select { |k, n| k.start_with?("fr fiche /admin/visitor_types @1440") && n.positive? }).not_to be_empty
    expect(totals.select { |k, n| k.start_with?("fr studio aiguillage @1440") && n.positive? }).not_to be_empty
    expect(results).to eq({})
  end
end
