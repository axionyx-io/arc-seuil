# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : CDC §7.5 (accessibilité, WCAG 2.1 AA : 2.1.1 clavier, 2.4.3 ordre de focus, 2.4.7 focus
# visible ; plan du lot 3, B15). Sur chaque vue du back-office et sur le lien visiteur, la touche Tab atteint chaque
# contrôle visible (et chaque zone défilante sans contrôle) une fois, dans l'ordre du document (aucun tabindex positif,
# aucun piège), et chaque arrêt
# montre un indicateur de focus. Parcours au clavier seul : connexion, registre, arrivée enregistrée ; questionnaire de
# pré-visite rempli et document déposé (VIS-13). Exigences couvertes : VIS-13.
RSpec.describe "Navigation au clavier (§7.5)", type: :system do
  # rubocop:disable RSpec/LeakyConstantDeclaration
  # Vues parcourues : BackOfficeViews::ALL (spec/support/back_office_views.rb), comparée au routeur par
  # spec/accessibility/back_office_views_spec.rb.
  # Contrôles atteignables attendus, dans l'ordre du document : visibles, actifs, hors sous-arbre masqué ou inerte.
  NUMBER_FOCUSABLES = <<~JS
    (() => {
      const selector = 'a[href], button:not([disabled]), input:not([disabled]):not([type=hidden]), select:not([disabled]), ' +
                       'textarea:not([disabled]), summary, [tabindex]:not([tabindex="-1"])';
      // Contenu d'un repli fermé (<details> sans open, sauf son résumé) : jamais un arrêt Tab, même si Chromium lui garde des
      // rectangles (identifiants « Avancé »).
      const folded = (el) => {
        const closed = el.closest('details:not([open])');
        return !!closed && !closed.querySelector(':scope > summary')?.contains(el);
      };
      // Barre d'outils et onglets (WAI-ARIA « toolbar », « tablist » : ruban et langues de l'éditeur, V2 point 15) : un seul
      // arrêt Tab, les autres éléments (tabindex="-1") se parcourent aux flèches ; prouvé par
      // spec/system/admin/rich_text_keyboard_spec.rb.
      const roving = (el) => el.getAttribute('tabindex') === '-1' && !!el.closest('[role=toolbar], [role=tablist]');
      const visible = (el) =>
        el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden' && !el.closest('[inert], [aria-hidden=true]') &&
        !folded(el) && !roving(el);
      // Zone défilante sans contrôle focalisable à l'intérieur (tableau large…) : le navigateur en fait un arrêt Tab, pour
      // qu'elle défile au clavier (WCAG 2.1.1) ; elle est attendue à sa place dans l'ordre du document.
      const scroller = (el) => {
        const style = getComputedStyle(el);
        const scrolls = (/(auto|scroll)/.test(style.overflowX) && el.scrollWidth > el.clientWidth) ||
                        (/(auto|scroll)/.test(style.overflowY) && el.scrollHeight > el.clientHeight);
        return scrolls && el !== document.documentElement && el !== document.body && !el.querySelector(selector);
      };
      const list = [...document.querySelectorAll('*')].filter((el) => (el.matches(selector) || scroller(el)) && visible(el));
      // Groupe de boutons radio : un seul arrêt (le coché, sinon le premier), comme le fait le navigateur.
      const seen = new Set();
      // (V2-13, réglage « Badges » : le coché n'est pas le premier ; l'arrêt suivait toujours le premier, contrairement au
      // commentaire ci-dessus et au navigateur.)
      const stops = list.filter((el) => {
        if (el.type !== 'radio' || !el.name) return true;
        if (seen.has(el.name)) return false;
        const group = list.filter((other) => other.type === 'radio' && other.name === el.name);
        const stop = group.find((other) => other.checked) || group[0];
        if (stop !== el) return false;
        seen.add(el.name);
        return true;
      });
      stops.forEach((el, i) => el.setAttribute('data-kbd', String(i)));
      return { stops: stops.length, positive: [...document.querySelectorAll('[tabindex]')].filter((el) => el.tabIndex > 0).length };
    })()
  JS
  ACTIVE = <<~JS
    (() => {
      const el = document.activeElement;
      if (!el || el === document.body) return null;
      const style = getComputedStyle(el);
      const ring = (style.outlineStyle !== 'none' && parseFloat(style.outlineWidth) > 0) || style.boxShadow !== 'none';
      return { kbd: el.getAttribute('data-kbd'), ring, name: (el.textContent || el.name || el.id || el.tagName).trim().slice(0, 40) };
    })()
  JS
  # rubocop:enable RSpec/LeakyConstantDeclaration

  before { Seuil::Seeds::Demo.new.run }

  # Attend la vue, puis que son nombre de contrôles soit stable sur 400 ms (données chargées après le premier rendu).
  def settle(selector = "main")
    expect(page).to have_css(selector, wait: 15)
    page.driver.with_playwright_page do |pw|
      pw.wait_for_load_state(state: "networkidle")
      count = "document.querySelectorAll('a[href], button, input, select, textarea').length"
      previous = -1
      25.times do
        current = pw.evaluate(count)
        break if current == previous

        previous = current
        sleep 0.4
      end
    end
  end

  # Parcourt la page à la touche Tab depuis son début ; rend [attendus, positifs, arrêts relevés].
  def tab_through
    page.driver.with_playwright_page do |pw|
      expected = pw.evaluate(NUMBER_FOCUSABLES)
      pw.evaluate("document.activeElement && document.activeElement.blur(); window.scrollTo(0, 0)")
      stops = []
      (expected["stops"] + 3).times do
        pw.keyboard.press("Tab")
        active = pw.evaluate(ACTIVE)
        break if active.nil? || (stops.any? && active["kbd"] == stops.first["kbd"])

        stops << active
      end
      [ expected, stops ]
    end
  end

  def check_keyboard(label)
    expected, stops = tab_through
    issues = []
    issues << "#{expected['positive']} tabindex positif(s)" if expected["positive"].positive?
    order = stops.map { |s| s["kbd"]&.to_i }
    if order != (0...expected["stops"]).to_a
      issues << "ordre ou couverture : #{stops.map { |st| "#{st['kbd'] || '?'}:#{st['name']}" }.inspect} au lieu de 0..#{expected['stops'] - 1}"
    end
    stops.reject { |s| s["ring"] }.each { |s| issues << "focus invisible sur « #{s['name']} »" }
    expect(issues).to eq([]), "#{label} : #{issues.join(' ; ')}"
    expected["stops"]
  end

  it "atteint chaque contrôle de chaque vue du back-office, dans l'ordre, avec un focus visible (iPad)" do
    driven_by :ipad_landscape
    sign_in_through_ui("b.keller")
    counts = BackOfficeViews::ALL.to_h do |route|
      visit "/app#{route == '/' ? '' : "##{route}"}"
      settle
      [ route, check_keyboard(route) ]
    end
    expect(counts.size).to eq(BackOfficeViews::ALL.size)
    expect(counts.values).to all(be_positive)
  end

  # V2 point 15 : la fiche du site avec ses éditeurs riches et l'onglet « Textes » du Studio. Tab
  # entre dans chaque éditeur puis en sort (jamais de piège au clavier, WCAG 2.1.2), dans l'ordre, focus visible.
  it "fiche du site (éditeurs riches) et onglet Textes du Studio : chaque contrôle dans l'ordre, focus visible (iPad)" do
    driven_by :ipad_landscape
    sign_in_through_ui("b.keller")
    site = Site.find_by!(name: "Acme SA — siège")
    visit "/app#/admin/sites/#{site.public_id}"
    settle("[data-testid='rich-welcome'] .ProseMirror")
    expect(check_keyboard("/admin/sites/:id (éditeurs riches)")).to be_positive
    visit "/app#/admin/studio"
    expect(page).to have_css(".studio-kiosks", wait: 15)
    within(".studio-tabs") { click_button "Textes" }
    settle("[data-testid='rich-site_text_badge_instructions'] .ProseMirror")
    # Le clic sur l'onglet a posé le point de départ de la touche Tab sur ce bouton : repartir du haut de la page, comme
    # après le chargement d'une vue (sinon le parcours commence au bouton « Textes » et les arrêts 0 à 34 manquent).
    page.driver.with_playwright_page do |pw|
      pw.evaluate("document.body.setAttribute('tabindex', '-1'); document.body.focus(); document.body.removeAttribute('tabindex')")
    end
    expect(check_keyboard("/admin/studio onglet Textes")).to be_positive
  end

  it "garde l'ordre et le focus visible avec l'aide « ? » ouverte et les premiers pas affichés (ADR-0027)" do
    driven_by :ipad_landscape
    sign_in_through_ui("b.keller")
    expect(page).to have_css("[data-testid='first-steps']")
    settle
    without_help = check_keyboard("/ premiers pas")
    find("[data-testid='help-toggle']").click
    expect(page).to have_css("[data-testid='help-panel']")
    expect(page.evaluate_script("!!document.activeElement.closest('[data-testid=help-panel]')")).to be(true) # focus entré
    settle
    # Le parcours complet repart du haut du document (le Tab suivant partirait sinon du panneau, où est le focus).
    page.execute_script("document.body.tabIndex = -1; document.body.focus(); document.body.removeAttribute('tabindex')")
    with_help = check_keyboard("/ premiers pas et aide ouverte")
    expect(with_help).to eq(without_help + 1) # le seul bouton « Fermer l'aide » en plus
  end

  # Lien visiteur, une page par finalité (VisitLink::PURPOSES : signer, questionnaire VIS-13, annuler, accord SMS NOT-07) : questionnaire
  # activé et document demandé pour le type de la première visite de démonstration.
  def guest_token(purpose)
    acme = Tenant.find_by!(slug: "acme")
    ActsAsTenant.with_tenant(acme) do
      participation = VisitVisitor.joins(:visit).where(visits: { status: "expected" }).order("visits.scheduled_at").first! # rendez-vous à venir (V2-2 : le jeu a aussi une venue passée)
      participation.visit.visitor_type.update!(questionnaire: true, document_requests: [
        { "key" => "assurance", "label_i18n" => { "fr" => "Attestation d'assurance" }, "required" => true }
      ])
      VisitLink.issue!(visit: participation.visit, visitor: participation.visitor, purpose: purpose).last
    end
  end

  VisitLink::PURPOSES.each do |purpose|
    it "atteint chaque contrôle du lien visiteur « #{purpose} », dans l'ordre, avec un focus visible" do
      driven_by :ipad_landscape
      visit "/visit/#{guest_token(purpose)}"
      settle("[data-testid=tenant-name]")
      content = { "sign" => "[data-testid=sign-form]", "questionnaire" => "[data-testid=questionnaire-form]", "cancel" => "form input[type=checkbox]",
                  "sms" => "[data-testid=sms-form] input[type=tel]" }
      expect(page).to have_css(content.fetch(purpose)) # page de la finalité affichée (pas une page vide)
      expect(check_keyboard("/visit/:token (#{purpose})")).to be_positive
    end
  end

  # RGPD-03 (contrôle qualité du 28/11) : page publique du texte de confidentialité de l'entité, citée par l'invitation.
  it "atteint chaque contrôle de la page publique de confidentialité, dans l'ordre, avec un focus visible" do
    driven_by :ipad_landscape
    visit "/visit/privacy/#{Tenant.find_by!(slug: 'acme').public_id}?locale=en"
    settle("[data-testid=privacy-page]")
    expect(check_keyboard("/visit/privacy/:id")).to be_positive
    expect_accessible("page publique de confidentialité")
  end

  # VIS-13 au clavier seul : champ texte, dépôt du document (le sélecteur de fichier s'ouvre à la touche Espace), envoi.
  it "remplit le questionnaire de pré-visite et dépose le document au clavier seul (VIS-13)" do
    driven_by :ipad_landscape
    attestation = Rails.root.join("tmp/attestation-clavier.pdf")
    File.binwrite(attestation, "%PDF-1.4\n% attestation fictive\n" + ("x" * 200))
    visit "/visit/#{guest_token('questionnaire')}"
    settle("[data-testid=questionnaire-form]")
    press_tab_until(find("[data-testid=questionnaire-form] input[type=file]"))
    page.driver.with_playwright_page do |pw|
      chooser = file_chooser_by_keyboard(pw)
      chooser.set_files(attestation.to_s)
    end
    expect(page).to have_css("[data-testid=questionnaire-form] button[type=submit]:not([disabled])") # fichier préparé
    press_tab_until(find("[data-testid=questionnaire-form] button[type=submit]"), max: 10)
    press_key("Enter")
    expect(page).to have_css("[data-testid='questionnaire-done']")
    documents = ActsAsTenant.with_tenant(Tenant.find_by!(slug: "acme")) do
      VisitVisitor.joins(:visit).where(visits: { status: "expected" }).order("visits.scheduled_at").first!.documents.pluck(:request_key)
    end
    expect(documents).to eq([ "assurance" ])
  ensure
    FileUtils.rm_f(attestation) if attestation
  end

  it "se connecte, ouvre le registre et enregistre une arrivée au clavier seul" do
    driven_by :ipad_landscape
    sign_in_by_keyboard("b.keller")
    press_tab_until(find("nav a", text: "Registre", exact_text: true, match: :first))
    press_key("Enter")
    expect(page).to have_css("[data-testid='registry-rows']", text: "Marie Curie", wait: 15)
    press_tab_until(find("[data-testid='registry-rows'] tr", text: "Marie Curie").find("button", text: "Enregistrer l'arrivée"))
    press_key("Enter")
    # Règlement non signé : le panneau s'ouvre au-dessus de la liste et prend le focus (WCAG 2.4.3) ; Échap le ferme et
    # rend le focus au bouton « Arrivé ».
    expect(page).to have_css("[data-testid='desk-policy']:focus")
    press_key("Escape")
    expect(page).to have_no_css("[data-testid='desk-policy']")
    expect(page.evaluate_script("document.activeElement.textContent.trim()")).to eq("Enregistrer l'arrivée")
    # Rouvert : depuis le panneau, Tab mène à la case « remis sur papier » (Espace), puis à la confirmation (Entrée).
    press_key("Enter")
    expect(page).to have_css("[data-testid='desk-policy']:focus")
    press_tab_until(find("[data-testid='desk-policy'] input[name='paper_policy']"))
    press_key("Space")
    press_tab_until(find("[data-testid='desk-policy'] button", text: "Enregistrer l'arrivée"), max: 10)
    press_key("Enter")
    within("[data-testid='registry-rows']") do
      expect(page).to have_css("tr", text: /Marie Curie.*Arrivée/m)
    end
  end

  # V2 point 16 (revue pi-M5) : la réconciliation de l'import PDF est MODALE ; 60 appuis sur Tab (puis Maj+Tab) ne
  # quittent jamais le dialogue (reste de la page inert), et Échap le ferme en rendant le focus au bouton.
  it "garde le focus dans la fenêtre d'import PDF (modale) et le rend au bouton par Échap" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- un parcours clavier
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/new"
    settle
    page.driver.with_playwright_page do |pw|
      chooser = pw.expect_file_chooser { find("[data-testid=rt-import-pdf]", match: :first).click }
      chooser.set_files(Rails.root.join("spec/fixtures/pdf_import/10_reglement_interieur.pdf").to_s)
    end
    expect(page).to have_css("[data-testid=pdf-import] [role=dialog][aria-modal=true]", wait: 20)
    inside = "!!document.activeElement?.closest('[data-testid=pdf-import]')"
    page.driver.with_playwright_page do |pw|
      escaped = %w[Tab Shift+Tab].flat_map do |key|
        60.times.filter_map do
          pw.keyboard.press(key)
          pw.evaluate("document.activeElement?.outerHTML?.slice(0, 80)") unless pw.evaluate(inside)
        end
      end
      expect(escaped).to eq([])
      pw.keyboard.press("Escape")
    end
    expect(page).to have_no_css("[data-testid=pdf-import]")
    expect(page).to have_css("[data-testid=rt-import-pdf]:focus")
    expect(page).to have_no_css("[inert]")
  end

  def press_key(key) = page.driver.with_playwright_page { |pw| pw.keyboard.press(key) }

  # Sélecteur de fichier ouvert au clavier : on attend l'ÉTAT (focus sur le champ, charge 42 le 14/11), puis Espace,
  # et Entrée si le premier appui se perd encore ; échec explicite sinon.
  def file_chooser_by_keyboard(pw)
    pw.wait_for_function("() => document.activeElement && document.activeElement.type === 'file'")
    # Espace SEUL (revue eb70c2a : un repli sur Entrée masquerait « Espace n'ouvre plus le champ fichier ») ; un second
    # appui d'Espace seulement si le premier s'est perdu sous charge, jamais une autre touche.
    chooser = 2.times.lazy.filter_map do
      pw.expect_file_chooser(timeout: 8_000) { pw.keyboard.press("Space") }
    rescue Playwright::TimeoutError
      nil
    end.first
    expect(chooser).not_to be_nil, "la touche Espace n'ouvre pas le sélecteur de fichier"
    chooser
  end

  # Connexion au clavier seul : le champ Identifiant a le focus à l'ouverture (autofocus) ; on l'attend, puis on tape.
  def sign_in_by_keyboard(login)
    visit "/app"
    page.driver.with_playwright_page do |pw|
      pw.wait_for_function("document.activeElement?.getAttribute('autocomplete') === 'username'")
      pw.keyboard.type(login)
      pw.keyboard.press("Tab")
      pw.keyboard.type(SignInHelpers::FAKE_PASSWORDS.fetch("acme"))
      pw.keyboard.press("Enter")
    end
    settle
  end

  # Presse Tab jusqu'à ce que le focus soit sur cet élément (Capybara) ; `max` arrêts au plus, sinon échec.
  def press_tab_until(element, max: 200)
    page.execute_script(<<~JS, element)
      document.querySelectorAll("[data-kbd-target]").forEach((el) => el.removeAttribute("data-kbd-target"));
      arguments[0].setAttribute("data-kbd-target", "");
    JS
    page.driver.with_playwright_page do |pw|
      max.times do
        pw.keyboard.press("Tab")
        return if pw.evaluate("document.activeElement?.hasAttribute('data-kbd-target') === true")
      end
    end
    raise "élément jamais atteint au clavier : #{element.text}"
  end
end
