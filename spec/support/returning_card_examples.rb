# frozen_string_literal: true

# Fiche du « déjà venu » au kiosque (point 2, réel de la revue de code du 12/12), partagée par Chromium
# (spec/system/v2/point2_group_portrait_spec.rb) et Safari (spec/system/webkit/returning_card_keyboard_webkit_spec.rb).
# Fiche complète (fonction et téléphone montrés, comme la démonstration) : la carte est à sa plus grande hauteur.
RETURNING_LABELS = { "fr" => [ nil, "Je suis déjà venu·e", "Valider" ], "de" => [ "Deutsch", "Ich war schon einmal hier", "Bestätigen" ],
                     "en" => [ "English", "I have been here before", "Confirm" ] }.freeze
# Matrice du contrôle au doigt du 12/12 : paysage, portrait, petite hauteur, trois langues ;
# 1180 × 500 : pied non collé, la page défile.
RETURNING_MATRIX = [ [ 1024, 768, "fr" ], [ 1180, 820, "fr" ], [ 1024, 768, "de" ], [ 1180, 820, "de" ], [ 1024, 768, "en" ],
                     [ 1024, 600, "de" ], [ 820, 1180, "fr" ], [ 820, 1180, "de" ], [ 768, 1024, "fr" ], [ 1180, 500, "fr" ] ].freeze

RSpec.shared_context "with a complete returning visitor card" do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:camille) do
    with_tenant(acme) do
      create(:visitor, first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil", email: "camille.exempla@exemple.ch",
                       salutation: "ms", job_title: "Cheffe de projet", phone: "+41790000053")
    end
  end

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      FormField.where(key: %w[job_title phone], requirement: "hidden").update_all(requirement: "optional") # rubocop:disable Rails/SkipsModelValidations
      visit = create(:visit, site: site, visitor_type: VisitorType.find_by!(key: "visitor"), scheduled_at: 3.days.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: camille, status: "left")
      create(:check_in, visit: visit, visitor: camille, site: site, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
    end
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    with_page { |pw| pw.get_by_role("button", name: text).first.tap_point }
  end

  def type_into(selector, text)
    with_page do |pw|
      pw.locator(selector).tap_point
      pw.keyboard.type(text, delay: 90)
    end
  end

  def open_card(lang = "fr", activate: true)
    activate ? activate_kiosk(create(:kiosk, site: site)) : visit("/kiosk")
    language, returning, confirm = RETURNING_LABELS.fetch(lang)
    tap_button(language) if language
    tap_button(returning)
    type_into("#returning-email", "camille.exempla@exemple.ch")
    tap_button(confirm)
    expect(page).to have_css("[data-testid='returning-card']")
  end

  # Champs de la fiche parcourus au VRAI clavier (Tab, puis Maj+Tab) : défilement du moteur et de la page. Pour chaque
  # champ atteint, le BLOC entier (libellé, champ, aide) doit tenir entre le haut visible de la carte (et de la fenêtre)
  # et le haut du pied collé (sinon le bas de la carte et de la fenêtre). Réel de la revue de code du 12/12 : WebKit arrêtait le
  # champ 4 px sous le pied et 16 px au-dessus de la carte, puis l'aide d'E-mail et de Téléphone 12 px sous le pied.
  # Rend les pas fautifs (px hors de la partie visible : under = bas du bloc - bas visible, above = haut visible - haut).
  def keyboard_walk_faults
    ids = page.evaluate_script("[...document.querySelectorAll('[data-testid=returning-card] .kiosk-field :is(input:not([type=hidden]), select)')].map((i) => i.id)")
    page.execute_script("document.getElementById(arguments[0]).focus()", ids.first)
    sleep 0.4
    measure = <<~JS
      (() => {
        const a = document.activeElement;
        const block = a.closest(".kiosk-field");
        const foot = document.querySelector("[data-testid=returning-card-actions]");
        const card = a.closest(".kiosk-choices");
        const r = block.getBoundingClientRect(), c = card.getBoundingClientRect(), s = getComputedStyle(card);
        const top = Math.max(0, c.top + parseFloat(s.borderTopWidth));
        let bottom = Math.min(window.innerHeight, c.bottom - parseFloat(s.borderBottomWidth));
        if (getComputedStyle(foot).position === "sticky") bottom = Math.min(bottom, foot.getBoundingClientRect().top);
        return { id: a.id, under: Math.round(r.bottom - bottom), above: Math.round(top - r.top) };
      })()
    JS
    steps = [ page.evaluate_script(measure).merge("key" => "focus") ]
    [ "Tab", "Shift+Tab" ].each do |key|
      (ids.size - 1).times do
        with_page { |pw| pw.keyboard.press(key) }
        sleep 0.4
        steps << page.evaluate_script(measure).merge("key" => key)
      end
    end
    expect(steps.map { |s| s["id"] }).to eq(ids + ids.reverse.drop(1)), steps.inspect
    steps.select { |s| s["under"].positive? || s["above"].positive? }
  end
end
