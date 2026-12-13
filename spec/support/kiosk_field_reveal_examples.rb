# frozen_string_literal: true

# Champs du kiosque parcourus au VRAI clavier, sur CHAQUE écran de saisie (réel de la revue de code du 12/12 sur a24b51ec : écran
# « Complétez », WebKit et Firefox 1024 × 768, Téléphone coupé de 7,8 px au Tab ; le recentrage de lib/reveal_field
# n'était branché que sur la fiche du « déjà venu·e »). Partagé par Chromium (spec/system/kiosk/field_reveal_keyboard_spec.rb),
# Safari (spec/system/webkit/field_reveal_keyboard_webkit_spec.rb) et Firefox (spec/system/firefox/…).
# Écrans de saisie du kiosque (inventaire par recherche des <input>, <select>, <textarea> sous app/frontend/kiosk) :
# e-mail du « déjà venu·e » (EmailField), fiche du « déjà venu·e » (ReturningCardForm), « Complétez » (FieldsScreen),
# identité (FieldsScreen), hôte (HostSearch), formulaire du type (FieldsScreen), tâches (Tasks), photo (Photo),
# e-mail du rendez-vous et du départ (EmailField). Chacun sur toute la matrice de la revue de code (RETURNING_MATRIX, 10 tailles et
# langues). Pour chaque champ atteint (Tab, puis Maj+Tab), le BLOC du champ (libellé, champ, aide ou erreur) tient dans la
# partie visible : fenêtre et chaque ancêtre qui rogne ou défile (1 px de marge, même mesure que le contrôle au doigt du 12/12),
# au-dessus du pied collé d'une carte.
FIELD_REVEAL_LANGUAGES = { "fr" => "Français", "de" => "Deutsch", "en" => "English" }.freeze

FIELD_REVEAL_MEASURE = <<~JS
  (() => {
    const CONTROLS = "input:not([type=hidden]), select, textarea";
    const screen = document.querySelector("[data-testid=kiosk-screen]");
    const list = [...screen.querySelectorAll(CONTROLS)].filter((e) => !e.disabled && e.getClientRects().length
      && getComputedStyle(e).visibility !== "hidden");
    const a = document.activeElement;
    const first = list[0], last = list[list.length - 1];
    const after = !!a && a !== last && !!(last.compareDocumentPosition(a) & Node.DOCUMENT_POSITION_FOLLOWING);
    const before = !!a && a !== first && !!(first.compareDocumentPosition(a) & Node.DOCUMENT_POSITION_PRECEDING);
    const radios = list.map((e, i) => (e.type === "radio" ? i : null)).filter((i) => i !== null);
    const base = { count: list.length, radios, after, before };
    const index = list.indexOf(a);
    if (index < 0) return { ...base, control: false };
    const k = a.closest(".kiosk-field, .field, .kiosk-check") || a;
    let top = 0, bot = innerHeight;
    for (let p = k.parentElement; p; p = p.parentElement)
      if (getComputedStyle(p).overflowY !== "visible") { const r = p.getBoundingClientRect(); top = Math.max(top, r.top + 1); bot = Math.min(bot, r.bottom - 1); }
    const f = a.closest("form")?.querySelector("[data-reveal-foot], [data-testid=returning-card-actions]");
    if (f && getComputedStyle(f).position === "sticky") bot = Math.min(bot, f.getBoundingClientRect().top);
    const r = k.getBoundingClientRect();
    return { ...base, control: true, index, id: a.id || a.name || a.type,
             above: +(top - r.top).toFixed(1), under: +(r.bottom - bot).toFixed(1) };
  })()
JS

RSpec.shared_context "with every kiosk input screen" do
  include_context "with a complete returning visitor card"

  before do
    acme.update!(photo_enabled: true)
    with_tenant(acme) do
      create(:user, name: "David Favre", login: "d.favre")
      contractor = VisitorType.find_by!(key: "contractor")
      # Formulaire du type assez long pour défiler (six champs facultatifs, dont une liste).
      %w[vehicule chantier badge_externe societe_mandante telephone_chantier].each do |key|
        create(:form_field, visitor_type: contractor, key: key, kind: "text", label_i18n: { "fr" => key.humanize, "de" => key.humanize, "en" => key.humanize })
      end
      contractor.reload.update!(flow: %w[identity host form tasks photo summary])
      # Entreprise obligatoire, comme au contrôle au doigt du 12/12 : « Complétez » la demande.
      VisitorType.find_by!(key: "visitor").form_fields.where(key: "company").update_all(requirement: "required") # rubocop:disable Rails/SkipsModelValidations
    end
  end

  # Pas du clavier, mesurés : Tab depuis le premier champ jusqu'après le dernier, puis Maj+Tab jusqu'avant le premier.
  # Rend [pas fautifs, indices de champs atteints, nombre de champs, indices des boutons radio].
  def keyboard_reveal_walk(label)
    page.execute_script(<<~JS)
      window.scrollTo(0, 0);
      document.querySelectorAll("[data-testid=kiosk-screen] *").forEach((e) => { if (e.scrollTop) e.scrollTop = 0; });
      const c = [...document.querySelectorAll("[data-testid=kiosk-screen] :is(input:not([type=hidden]), select, textarea)")]
        .filter((e) => !e.disabled && e.getClientRects().length && getComputedStyle(e).visibility !== "hidden");
      c[0].focus();
    JS
    sleep 0.35
    steps = []
    first = page.evaluate_script(FIELD_REVEAL_MEASURE)
    steps << first.merge("key" => "focus")
    limit = (first["count"] * 3) + 8
    [ [ "Tab", "after" ], [ "Shift+Tab", "before" ] ].each do |key, stop|
      limit.times do
        with_page { |pw| pw.keyboard.press(key) }
        sleep 0.35
        s = page.evaluate_script(FIELD_REVEAL_MEASURE)
        break if s[stop]

        steps << s.merge("key" => key) if s["control"]
      end
    end
    faults = steps.select { |s| s["under"] > 0.5 || s["above"] > 0.5 }.map { |s| "#{label} #{s['key']} #{s['id']} #{s.slice('under', 'above')}" }
    [ faults, steps.map { |s| s["index"] }.uniq, first["count"], first["radios"] ]
  end

  # Un écran sur toute la matrice de la revue de code : taille, puis langue (boutons de l'en-tête), puis parcours au clavier.
  def reveal_matrix_faults(screen_name)
    faults = []
    RETURNING_MATRIX.each do |width, height, lang|
      with_page { |pw| pw.set_viewport_size(width: width, height: height) }
      language = FIELD_REVEAL_LANGUAGES.fetch(lang)
      click_button(language) unless page.has_css?(".lang__button--active", text: language, wait: 0)
      expect(page).to have_css(".lang__button--active", text: language)
      sleep 0.4
      found, reached, count, radios = keyboard_reveal_walk("#{screen_name} #{width}x#{height} #{lang}")
      # Chaque champ est atteint au clavier (un groupe radio n'en compte qu'un).
      expect((0...count).to_a - radios - reached).to eq([]), "#{screen_name} #{width}x#{height} #{lang} : champs non atteints"
      faults.concat(found)
    end
    with_page { |pw| pw.set_viewport_size(width: 1024, height: 768) }
    click_button("Français") unless page.has_css?(".lang__button--active", text: "Français", wait: 0)
    faults
  end

  def back_to_welcome
    visit "/kiosk"
    expect(page).to have_button("Je n'ai pas de rendez-vous")
  end

  def every_input_screen_faults
    faults = []
    activate_kiosk(create(:kiosk, site: site))
    # Déjà venu·e : e-mail, fiche, puis « Complétez » (geste de la revue de code : prénom et nom changés sur la fiche, une autre
    # personne, sa fiche n'est pas reprise ; entreprise obligatoire à remplir).
    click_button "Je suis déjà venu·e"
    expect(page).to have_field("returning-email")
    faults += reveal_matrix_faults("e-mail déjà venu·e")
    fill_in "returning-email", with: "camille.exempla@exemple.ch"
    click_button "Valider"
    expect(page).to have_css("[data-testid='returning-card']")
    faults += reveal_matrix_faults("fiche déjà venu·e")
    fill_in "card-first_name", with: "Dominique"
    fill_in "card-last_name", with: "Martin"
    click_button "Continuer"
    click_button "Visiteur"
    fill_in "host-query", with: "Fav"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='complete-info']")
    faults += reveal_matrix_faults("Complétez")
    back_to_welcome
    # Sans rendez-vous, intervenant : identité, hôte, formulaire, tâches, photo.
    click_button "Je n'ai pas de rendez-vous"
    click_button "Intervenant"
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='identity']")
    faults += reveal_matrix_faults("identité")
    fill_in "Prénom", with: "Léa"
    fill_in "Nom", with: "Monteuse"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    expect(page).to have_button("David Favre")
    faults += reveal_matrix_faults("hôte")
    click_button "David Favre"
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='form']")
    faults += reveal_matrix_faults("formulaire")
    click_button "Continuer"
    expect(page).to have_css("[data-testid='tasks']")
    faults += reveal_matrix_faults("tâches")
    all("[data-testid='tasks'] input[type='checkbox']").each(&:click)
    click_button "Je confirme"
    expect(page).to have_css("[data-testid='photo-consent']")
    faults += reveal_matrix_faults("photo")
    back_to_welcome
    # Rendez-vous et départ : e-mail.
    click_button "J'ai un rendez-vous"
    expect(page).to have_field("appointment-email")
    faults += reveal_matrix_faults("e-mail rendez-vous")
    back_to_welcome
    click_button "Je quitte le bâtiment"
    expect(page).to have_field("departure-email")
    faults + reveal_matrix_faults("e-mail départ")
  end
end
