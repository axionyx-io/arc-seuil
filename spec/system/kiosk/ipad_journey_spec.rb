# frozen_string_literal: true

require "rails_helper"

# Recette du lot 1 (CDC §11.1, plan §1.3) : « parcours complet sur iPad en FR/DE/EN, signature et récapitulatif ».
# Émulation iPad (iPadOS 17, tactile, densité 2) en paysage 1024×768 et en portrait 820×1180, sur l'accueil partagé
# Acme/Globex. Gestes au doigt : touchers (`tap`) et signature tracée par de vrais événements tactiles (CDP).
# Chaque écran est contrôlé (pas de défilement horizontal, cibles ≥ 44 × 44 px, police ≥ 18 px, CDC §7.5) et
# photographié dans tmp/recette/captures. Depuis le lot 3 (B15), chaque écran passe
# aussi le contrôle WCAG 2.1 AA d'axe-core (aucune violation sérieuse ni critique, spec/support/accessibility.rb), avec
# le zoom permis et des contrôles en touch-action: manipulation (le double-tap n'y zoome pas).
# Lot 4 : parcours de l'intervenant par tous les écrans du parcours, consignes de sécurité (KIO-12) et photo avec
# consentement (KIO-11, caméra simulée) compris. Chaque contrôle annonce son écran (`screen:`), vérifié sur la page
# (data-screen) : spec/accessibility/back_office_views_spec.rb exige que tout écran de screens.ts y passe.
# V2-1 : le pointage des employés (OPT-02) a quitté le kiosque ; l'accueil n'a plus de bouton « employé ».
# Exigences couvertes : KIO-11, KIO-12, CDC §7.5, V2-1.

# Libellés attendus par langue : la spec échoue si une traduction manque ou change.
IPAD_JOURNEY_LABELS = {
  "fr" => { language: "Français", announced: "J'ai un rendez-vous", unannounced: "Je n'ai pas de rendez-vous",
            leaving: "Je quitte le bâtiment", type: "Visiteur", first: "Prénom", last: "Nom", continue: "Continuer",
            accept: "J'ai lu et j'accepte", told: "David Favre est prévenu·e", finish: "Terminer",
            goodbye: "Votre départ est enregistré", hello: "Bonjour Marie Curie", returning: "Je suis déjà venu·e", validate: "Valider", waiting: "Salon du rez", contractor: "Intervenant", vehicle: "Plaque du véhicule",
            tasks: "Je confirme", safety: "J'ai pris connaissance des consignes", safety_text: "Gilet orange sur le quai.",
            photo: "Prendre la photo" },
  "de" => { language: "Deutsch", announced: "Ich habe einen Termin", unannounced: "Ich habe keinen Termin",
            leaving: "Ich verlasse das Gebäude", type: "Besucher", first: "Vorname", last: "Nachname", continue: "Weiter",
            accept: "Gelesen und akzeptiert", told: "David Favre wurde über Ihre Ankunft informiert", finish: "Fertig",
            goodbye: "Ihre Abmeldung ist erfasst", hello: "Guten Tag Marie Curie", returning: "Ich war schon einmal hier", validate: "Bestätigen", waiting: "Lounge EG", contractor: "Handwerker", vehicle: "Kennzeichen",
            tasks: "Ich bestätige", safety: "Ich habe die Anweisungen zur Kenntnis genommen",
            safety_text: "Orange Weste an der Rampe.", photo: "Foto aufnehmen" },
  "en" => { language: "English", announced: "I have an appointment", unannounced: "I don't have an appointment",
            leaving: "I'm leaving the building", type: "Visitor", first: "First name", last: "Last name", continue: "Continue",
            accept: "I have read and accept", told: "David Favre has been told", finish: "Done",
            goodbye: "Your departure is recorded", hello: "Hello Marie Curie", returning: "I have been here before", validate: "Confirm", waiting: "Ground-floor lounge", contractor: "Contractor", vehicle: "Licence plate",
            tasks: "I confirm", safety: "I have read the instructions", safety_text: "Orange vest on the dock.",
            photo: "Take the photo" }
}.freeze

RSpec.describe "Recette lot 1 : parcours complet sur iPad (FR, DE, EN)", :aggregate_failures, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let!(:safety) do
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "safety", version: 1, active: true, validity_days: 365,
                      title_i18n: { "fr" => "Sécurité", "de" => "Sicherheit", "en" => "Safety" },
                      body_i18n: { "fr" => "Le port du badge est **obligatoire**.", "de" => "Das Tragen des Badges ist **Pflicht**.",
                                   "en" => "Wearing the badge is **mandatory**." })
    end
  end
  let(:captures) { Rails.root.join("tmp/recette/captures") }


  before do
    map_groups!(acme)
    hall.site_tenant_for(acme).update_settings!(texts: { "waiting_area" => { "fr" => "Salon du rez", "de" => "Lounge EG", "en" => "Ground-floor lounge" } })
  end

  attr_accessor :capture_prefix

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    with_page { |pw| pw.get_by_role("button", name: text).first.tap_point }
  end

  # Signature au doigt : événements tactiles réels (touchstart/touchmove/touchend) envoyés par le protocole CDP.
  def sign_with_finger
    with_page do |pw|
      box = pw.locator("[data-testid=signature-pad]").bounding_box
      x = box["x"] + 30
      y = box["y"] + (box["height"] / 2)
      cdp = pw.context.new_cdp_session(pw)
      touch = ->(type, points) { cdp.send_message("Input.dispatchTouchEvent", params: { type: type, touchPoints: points }) }
      touch.call("touchStart", [ { x: x, y: y } ])
      # Cadence d'un doigt (une image sur 60) et arrêt avant de lever : sans quoi Chromium y voit un « fling »
      # et le toucher suivant ne fait qu'arrêter ce geste au lieu de valider (comportement réel d'iPadOS aussi).
      30.times do |i|
        touch.call("touchMove", [ { x: x + (8 * (i + 1)), y: y + (i.even? ? -20 : 20) } ])
        sleep 0.016
      end
      sleep 0.15
      touch.call("touchEnd", [])
      cdp.detach
    end
  end

  def read_to_end
    expect(page).to have_css("[data-testid='policy-text']")
    page.execute_script("const el = document.querySelector('[data-testid=policy-text]'); el.scrollTop = el.scrollHeight;")
    # La consigne « faites défiler » disparaît une fois le texte lu : la mise en page est alors stable pour le doigt.
    expect(page).to have_no_css(".kiosk-hint")
  end

  # Contrôles d'ergonomie de l'écran courant (CDC §7.5), puis capture à l'échelle CSS.
  def check_screen!(name, screen:)
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='#{screen}']")
    issues = with_page { |pw| pw.evaluate(<<~JS) }
      () => {
        const issues = [];
        const root = document.documentElement;
        if (root.scrollWidth > window.innerWidth + 1) issues.push(`défilement horizontal ${root.scrollWidth} > ${window.innerWidth}`);
        document.querySelectorAll('[data-testid=kiosk-screen] :is(button, input, select, a)').forEach((el) => {
          if (!el.getBoundingClientRect().width || getComputedStyle(el).visibility === 'hidden') return;
          // Case à cocher : la cible du doigt est son libellé entier (label englobant), mesuré et lu à sa place.
          const target = el.matches('input[type=checkbox], input[type=radio]') && el.closest('label') ? el.closest('label') : el;
          const box = target.getBoundingClientRect();
          const label = (target.textContent || el.getAttribute('aria-label') || el.id || el.tagName).trim().slice(0, 40);
          if (box.width < 44 || box.height < 44) issues.push(`cible « ${label} » ${Math.round(box.width)}×${Math.round(box.height)}`);
          const size = parseFloat(getComputedStyle(target).fontSize);
          if (size < 18) issues.push(`police « ${label} » ${size}px`);
          // Zoom permis (WCAG 1.4.4) : un double-tap sur un contrôle ne doit pas zoomer ni avaler le second toucher.
          const touch = getComputedStyle(el).touchAction;
          if (touch !== 'manipulation') issues.push(`touch-action « ${label} » ${touch}`);
        });
        return issues;
      }
    JS
    expect(issues).to eq([]), "#{name} : #{issues.join(' ; ')}"
    expect_accessible("kiosque #{capture_prefix}-#{name}") # WCAG 2.1 AA, axe-core (lot 3, B15)
    FileUtils.mkdir_p(captures)
    with_page { |pw| pw.screenshot(path: captures.join("#{capture_prefix}-#{name}.png").to_s, scale: "css", animations: "disabled") }
  end

  def open_kiosk(locale)
    activate_kiosk(create(:kiosk, site: hall))
    expect(page).to have_css("[data-testid='entity-choice']")
    tap_button(IPAD_JOURNEY_LABELS.dig(locale, :language))
    check_screen!("01-entite", screen: "welcome")
    tap_button("Acme SA")
    expect(page).to have_css("[data-testid='action-choice']")
    expect(page).to have_no_css("body > .flash") # « Tablette activée » ne reste pas sous les yeux des visiteurs
    check_screen!("02-accueil", screen: "welcome")
  end

  def sign_policy(locale)
    read_to_end
    sign_with_finger
    check_screen!("04-reglement", screen: "policy")
    tap_button(IPAD_JOURNEY_LABELS.dig(locale, :accept))
  end

  def summary!(locale)
    expect(page).to have_css("[data-testid='summary']", text: IPAD_JOURNEY_LABELS.dig(locale, :told))
    expect(page).to have_content(IPAD_JOURNEY_LABELS.dig(locale, :waiting)).and have_css("[data-testid='departure-qr']")
    check_screen!("05-recapitulatif", screen: "summary")
  end

  # Signature enregistrée : version courante, échéance = validité du règlement, image chiffrée au repos.
  def expect_signature!(visitor)
    signature = with_tenant(acme) { Signature.find_by!(visitor: visitor, policy: safety) }
    raw = File.binread(ActiveStorage::Blob.service.path_for(signature.image.blob.key))
    expect([ signature.policy_version, signature.expires_at.to_date, raw.start_with?("\x89PNG".b), signature.image.download.start_with?("\x89PNG".b) ])
      .to eq([ 1, (signature.signed_at + 365.days).to_date, false, true ])
  end

  # Parcours de l'intervenant : type, identité, hôte, formulaire, tâches, photo, consignes, récapitulatif (le règlement
  # est prouvé par les deux autres parcours).
  def contractor_setup!
    acme.update!(photo_enabled: true)
    with_tenant(acme) do
      type = VisitorType.find_by!(key: "contractor")
      create(:form_field, visitor_type: type, key: "vehicule", kind: "text", label_i18n: IPAD_JOURNEY_LABELS.transform_values { |l| l[:vehicle] })
      type.reload.update!(flow: %w[identity host form tasks safety photo summary],
                          safety_text_i18n: IPAD_JOURNEY_LABELS.transform_values { |l| l[:safety_text] })
    end
  end

  def contractor_journey!(locale)
    labels = IPAD_JOURNEY_LABELS.fetch(locale)
    tap_button(labels[:unannounced])
    check_screen!("03-type", screen: "type")
    tap_button(labels[:contractor])
    fill_in labels[:first], with: "Léa"
    fill_in labels[:last], with: "Monteuse"
    tap_button(labels[:continue])
    fill_in(find("#host-query")[:id], with: "Fav")
    tap_button("David Favre")
    fill_in labels[:vehicle], with: "VD 123 456"
    check_screen!("03c-formulaire", screen: "form")
    tap_button(labels[:continue])
    expect(page).to have_css("[data-testid='tasks']")
    with_page { |pw| pw.locator("[data-testid=tasks] label").all.each(&:tap_point) }
    check_screen!("04b-taches", screen: "tasks")
    tap_button(labels[:tasks])
    # Consignes à leur place dans le parcours réglé, avant la photo (audit neutre du 26/11 : elles ne
    # venaient qu'après un refus du serveur).
    expect(page).to have_css("[data-testid='safety-text']", text: labels[:safety_text])
    expect(page).to have_no_css(".kiosk-error")
    check_screen!("04c-consignes", screen: "safety")
    tap_button(labels[:safety])
    with_page { |pw| pw.locator("[data-testid=photo-consent]").tap_point }
    expect(page).to have_button(labels[:photo], disabled: false)
    check_screen!("04d-photo", screen: "photo")
    tap_button(labels[:photo])
    with_page { |pw| pw.locator("[data-testid=photo-confirm]").tap_point }
    summary!(locale) # arrivée acceptée du premier envoi
  end

  # Caméra simulée dans les deux orientations (spec/support/capybara.rb) : la photo se prend comme sur la tablette.
  { ipad_landscape: %w[fr de en], ipad_portrait: %w[fr de en] }.each do |device, locales|
    describe "en #{device == :ipad_landscape ? 'paysage 1024×768' : 'portrait 820×1180'}" do
      before { driven_by :"#{device}_camera" }

      locales.each do |locale|
        it "pré-annoncé : QR, règlement signé au doigt, récapitulatif, puis départ par le QR de sortie (#{locale})" do # rubocop:disable RSpec/ExampleLength -- parcours entier, salutation V2-4 comprise
          self.capture_prefix = "#{device}-#{locale}-preannonce"
          participation = with_tenant(acme) do
            visit = create(:visit, site: hall, scheduled_at: Time.current, host_user: create(:user, name: "David Favre", login: "d.favre"),
                                   visitor_type: VisitorType.find_by!(key: "visitor"))
            create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA"))
          end

          open_kiosk(locale)
          tap_button(IPAD_JOURNEY_LABELS.dig(locale, :announced))
          expect(page).to have_css("[data-testid='qr-scanner']")
          check_screen!("03-qr", screen: "expected")
          present_qr(with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") })
          expect(page).to have_css("[data-testid='identity-confirm']", text: "Marie C.") # décision 22h00 : étiquette seule
          check_screen!("03b-est-ce-bien-vous", screen: "expected")
          tap_button(KioskHelpers::ITS_ME.fetch(locale))
          expect(page).to have_css("[data-testid='greeting']", text: IPAD_JOURNEY_LABELS.dig(locale, :hello)) # V2-4 ensuite
          sign_policy(locale)
          summary!(locale)
          expect_signature!(participation.visitor)
          check_in = with_tenant(acme) { CheckIn.find_by!(visitor: participation.visitor) }

          with_page { |pw| pw.locator("button.kiosk-choice--primary", hasText: IPAD_JOURNEY_LABELS.dig(locale, :finish)).tap_point }
          expect(page).to have_css("[data-testid='entity-choice']")
          tap_button(IPAD_JOURNEY_LABELS.dig(locale, :language))
          tap_button("Acme SA")
          tap_button(IPAD_JOURNEY_LABELS.dig(locale, :leaving))
          check_screen!("06-depart", screen: "departure")
          present_qr(with_tenant(acme) { QrToken.departure(check_in) })
          expect(page).to have_css("[data-testid='goodbye']", text: IPAD_JOURNEY_LABELS.dig(locale, :goodbye))
          check_screen!("07-au-revoir", screen: "departure")
          expect(with_tenant(acme) { [ check_in.reload.left_at.present?, check_in.visit.reload.status ] }).to eq([ true, "left" ])
        end

        it "sans rendez-vous : type, identité, hôte cherché, règlement signé au doigt, récapitulatif (#{locale})" do
          self.capture_prefix = "#{device}-#{locale}-sans-rdv"
          labels = IPAD_JOURNEY_LABELS.fetch(locale)
          open_kiosk(locale)
          tap_button(labels[:unannounced])
          tap_button(labels[:type])
          fill_in labels[:first], with: "Lise"
          fill_in labels[:last], with: "Meitner"
          check_screen!("03-identite", screen: "identity")
          tap_button(labels[:continue])
          fill_in(find("#host-query")[:id], with: "Fav")
          expect(page).to have_button("David Favre")
          check_screen!("03b-hote", screen: "host")
          tap_button("David Favre")
          sign_policy(locale)
          summary!(locale)
          visitor = with_tenant(acme) { CheckIn.sole.visitor }
          expect(visitor.full_name).to eq("Lise Meitner")
          expect_signature!(visitor)
        end

        # V2-2 : « Je suis déjà venu·e », e-mail au doigt, « Jean S. ? » puis « C'est bien moi », motif.
        it "déjà venu·e : e-mail, étiquette, confirmation, motif (#{locale})" do
          self.capture_prefix = "#{device}-#{locale}-deja-venu"
          with_tenant(acme) do
            visitor = create(:visitor, first_name: "Jean", last_name: "Specimen", email: "jean.specimen@exemple.ch", salutation: "mr")
            visit = create(:visit, site: hall, scheduled_at: 3.days.ago, status: "left")
            create(:visit_visitor, visit: visit, visitor: visitor, status: "left")
            create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
          end
          open_kiosk(locale)
          tap_button(IPAD_JOURNEY_LABELS.dig(locale, :returning))
          with_page { |pw| pw.locator("#returning-email").tap_point }
          with_page { |pw| pw.keyboard.type("jean.specimen@exemple.ch", delay: 60) }
          check_screen!("04-deja-venu", screen: "returning")
          tap_button(IPAD_JOURNEY_LABELS.dig(locale, :validate))
          # Point 2 de la fiche V2 : la fiche du contact remplace « Est-ce bien vous ? » (une seule personne pour l'adresse).
          expect(page).to have_css("[data-testid='returning-card']")
          check_screen!("04b-fiche-contact", screen: "returning")
          tap_button({ "fr" => "Continuer", "de" => "Weiter", "en" => "Continue" }.fetch(locale.to_s))
          expect(page).to have_button(IPAD_JOURNEY_LABELS.dig(locale, :type))
        end

        # V2-1 (Axionyx 02/12, décision Q1) : plus de pointage au kiosque, même avec l'ancien réglage activé.
        it "accueil sans bouton employé, ancien réglage activé (#{locale})" do
          self.capture_prefix = "#{device}-#{locale}-sans-employe"
          acme.update!(employee_presence_enabled: true)
          hall.site_tenant_for(acme).update_settings!("employee_presence" => true)
          open_kiosk(locale)
          expect(page).to have_button(IPAD_JOURNEY_LABELS.dig(locale, :announced))
          expect(page).to have_no_css("[data-action='employee']")
        end

        it "intervenant : type, identité, hôte, formulaire, tâches, photo consentie, consignes, récapitulatif (#{locale})" do
          self.capture_prefix = "#{device}-#{locale}-intervenant"
          contractor_setup!
          open_kiosk(locale)
          contractor_journey!(locale)
          state = with_tenant(acme) { CheckIn.sole.then { |c| [ c.safety_viewed_at.present?, c.photo.attached?, c.visitor.full_name ] } }
          expect(state).to eq([ true, true, "Léa Monteuse" ])
        end
      end
    end
  end
end
