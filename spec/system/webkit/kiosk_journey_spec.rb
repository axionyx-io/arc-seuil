# frozen_string_literal: true

require "rails_helper"

# Passe Safari de la borne (GO d'Axionyx du 28/11 12h55, lot C) : la borne tourne sur Safari iPad et n'avait jamais été
# rendue en WebKit. Parcours COMPLETS, au doigt, dans le moteur WebKit de Playwright, en iPad paysage 1024×768 et portrait
# 768×1024, préférence du système claire ET sombre : activation par code, accueil (choix de l'entité, 5 actions), visiteur
# attendu trouvé par son nom, règlement lu et signé au doigt, récapitulatif avec Wi-Fi à l'écran, départ ; sans
# rendez-vous ; intervenant (formulaire, tâches, consignes en vidéo regardée jusqu'au bout, photo consentie) ; livreur.
# À chaque écran : aucun débordement horizontal, cibles ≥ 44 px, contrôles principaux visibles sans défiler (comme
# spec/system/kiosk/landscape_above_fold_spec.rb l'exige en Chromium), aucune erreur de console, WCAG 2.1 AA (axe-core),
# capture tmp/recette/captures/webkit-kiosque-*.png.
# Exigences couvertes : KIO-01, KIO-03, KIO-04, KIO-05, KIO-06, KIO-07, KIO-11, KIO-12, KIO-14, KIO-15, NOT-03, CDC §7.5.
RSpec.describe "Passe Safari (WebKit) : parcours complets de la borne", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:video) { Rails.root.join("spec/fixtures/files/consignes_2s.mp4") }

  before do
    map_groups!(acme)
    acme.update!(photo_enabled: true)
    link = hall.site_tenant_for(acme)
    link.update_settings!("employee_presence" => true, texts: { "waiting_area" => { "fr" => "Salon du rez" } })
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "safety", version: 1, active: true, validity_days: 365,
                      title_i18n: { "fr" => "Règlement du site" }, body_i18n: { "fr" => "Le port du badge est **obligatoire**. " * 120 })
      contractor = VisitorType.find_by!(key: "contractor")
      create(:form_field, visitor_type: contractor, key: "vehicule", kind: "text", label_i18n: { "fr" => "Plaque du véhicule" })
      contractor.reload.update!(flow: %w[identity host form tasks safety photo summary],
                                safety_text_i18n: { "fr" => "Gilet orange sur le quai." })
      contractor.safety_video.attach(io: File.open(video), filename: "consignes.mp4", content_type: "video/mp4")
      create(:user, name: "David Favre", login: "d.favre")
    end
  end

  # Wi-Fi invité à l'écran (visiteur sans e-mail) : la phrase du jour du site, remise comme le ferait WifiCredentialJob.
  def enable_wifi
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    link = hall.site_tenant_for(acme)
    link.update!(settings: link.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Guest",
                 wifi_passphrase: "Phrase-du-Jour-2026", wifi_passphrase_updated_at: Time.current)
  end

  def expected_visitor(first, last)
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: Time.current, host_user: User.find_by!(login: "d.favre"),
                             visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: first, last_name: last, company: "Radium SA", email: nil))
    end
  end

  attr_accessor :prefix

  def check!(name, screen: nil, visible: [])
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='#{screen}']") if screen
    # Contrôles de la borne (police ≥ 18 px, touch-action) sur l'écran Vue ; l'activation est une page serveur.
    check_webkit_screen!("kiosque-#{prefix}-#{name}", visible: visible, kiosk: screen.present?,
                                                      scope: screen ? "[data-testid=kiosk-screen]" : "body")
    webkit_accessible!("webkit kiosque #{prefix}-#{name}")
  end

  def open_kiosk
    watch_console!
    code = create(:kiosk, site: hall).issue_activation_code!
    visit "/kiosk"
    expect(page).to have_field("code")
    expected_http_error!(401, "/kiosk") # tablette pas encore activée : page d'activation servie en 401 (KIO-15)
    check!("00-activation", visible: [ "#code", "[data-testid=activation-card] [type=submit]" ])
    fill_in "code", with: code
    finger_tap("Activer")
    expect(page).to have_css("[data-testid='entity-choice']")
    check!("01-entite", screen: "welcome")
    finger_tap("Acme SA")
    expect(page).to have_css(".kiosk-choices .kiosk-choice", count: 5)
    expect(page).to have_no_css("body > .flash", wait: 12)
    check!("02-accueil", screen: "welcome", visible: [ ".kiosk-choices .kiosk-choice" ])
  end

  def sign_policy!
    expect(page).to have_css("[data-testid='policy-text']")
    page.execute_script("const el = document.querySelector('[data-testid=policy-text]'); el.scrollTop = el.scrollHeight;")
    expect(page).to have_no_css(".kiosk-hint")
    finger_signature
    expect(page).to have_button("J'ai lu et j'accepte", disabled: false)
    check!("04-reglement", screen: "policy", visible: [ "[data-testid='sign']" ])
    finger_tap("J'ai lu et j'accepte")
  end

  def summary!(name)
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    check!(name, screen: "summary", visible: [ "[data-testid='summary'] .kiosk-lead" ])
    finger_tap("Terminer")
    expect(page).to have_css("[data-testid='entity-choice']")
  end

  def back_to_acme
    finger_tap("Acme SA")
    expect(page).to have_css("[data-testid='action-choice']")
  end

  def signed_png?(visitor)
    with_tenant(acme) { Signature.find_by!(visitor: visitor).image.download.start_with?("\x89PNG".b) }
  end

  { ipad_webkit_landscape: "paysage", ipad_webkit_portrait: "portrait" }.each do |driver, orientation|
    %w[light dark].each do |scheme|
      describe "#{orientation}, système #{scheme == 'light' ? 'clair' : 'sombre'}" do
        before do
          driven_by driver
          color_scheme!(scheme)
        end

        # V2-3 / V2-4 : plus de recherche par nom ; attendu SANS adresse e-mail (Q6) : QR de l'invitation, salutation avant de
        # continuer ; départ par le QR de sortie.
        it "attendu par son QR (sans e-mail), règlement signé au doigt, Wi-Fi à l'écran, puis départ par son QR de sortie" do
          self.prefix = "#{orientation}-#{scheme}-attendu"
          enable_wifi
          participation = expected_visitor("Claire", "Exemple")
          open_kiosk
          expect(service_worker_ready?).to be(true) # KIO-15 : page de repli hors ligne servie par le service worker
          finger_tap("J'ai un rendez-vous")
          expect(page).to have_css("[data-testid='no-email-hint']", text: "Pas d'adresse e-mail ?")
          present_qr(with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") })
          expect(page).to have_css("[data-testid='identity-confirm']", text: "Claire E. ?")
          check!("03-recherche", screen: "expected", visible: [ "[data-testid='identity-confirm'] .kiosk-choice--primary" ])
          finger_tap("C'est bien moi")
          sign_policy!
          expect(page).to have_css("[data-testid='summary']")
          check_in = with_tenant(acme) { CheckIn.find_by!(visitor: participation.visitor) }
          with_tenant(acme) { GuestWifi.issue!(check_in) } # ce que fait WifiCredentialJob
          expect(page).to have_css("[data-testid='wifi-screen']", wait: 8)
          summary!("05-recapitulatif-wifi")
          expect(signed_png?(participation.visitor)).to be(true)

          back_to_acme
          finger_tap("Je quitte le bâtiment")
          check!("06-depart", screen: "departure", visible: [ "#departure-email" ])
          present_qr(with_tenant(acme) { QrToken.departure(check_in) })
          expect(page).to have_css("[data-testid='goodbye']", text: "Au revoir Claire Exemple")
          check!("07-au-revoir", screen: "departure")
          expect(with_tenant(acme) { check_in.reload.left_at }).to be_present
        end

        it "sans rendez-vous : type, identité, hôte cherché, règlement signé au doigt, récapitulatif" do
          self.prefix = "#{orientation}-#{scheme}-sans-rdv"
          open_kiosk
          finger_tap("Je n'ai pas de rendez-vous")
          expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='type']")
          check!("03-type", screen: "type")
          finger_tap("Visiteur")
          fill_in "Prénom", with: "Lise"
          fill_in "Nom", with: "Meitner"
          check!("03a-identite", screen: "identity")
          finger_tap("Continuer")
          fill_in "host-query", with: "Fav"
          expect(page).to have_button("David Favre")
          check!("03b-hote", screen: "host")
          finger_tap("David Favre")
          sign_policy!
          summary!("05-recapitulatif")
          expect(signed_png?(with_tenant(acme) { CheckIn.sole.visitor })).to be(true)
        end

        it "intervenant : formulaire, tâches, consignes en vidéo regardée jusqu'au bout, photo consentie" do
          self.prefix = "#{orientation}-#{scheme}-intervenant"
          open_kiosk
          finger_tap("Je n'ai pas de rendez-vous")
          finger_tap("Intervenant")
          fill_in "Prénom", with: "Léa"
          fill_in "Nom", with: "Monteuse"
          finger_tap("Continuer")
          fill_in "host-query", with: "Fav"
          finger_tap("David Favre")
          fill_in "Plaque du véhicule", with: "VD 123 456"
          check!("03c-formulaire", screen: "form")
          finger_tap("Continuer")
          expect(page).to have_css("[data-testid='tasks']")
          with_pw { |pw| pw.locator("[data-testid=tasks] label").all.each(&:tap_point) }
          check!("04b-taches", screen: "tasks")
          finger_tap("Je confirme")
          expect(page).to have_css("[data-testid='safety-video']")
          expect(page).to have_button("J'ai pris connaissance des consignes", disabled: true)
          check!("04c-consignes-video", screen: "safety")
          with_pw { |pw| pw.evaluate("document.querySelector('[data-testid=safety-video]').play()") }
          expect(page).to have_button("J'ai pris connaissance des consignes", disabled: false, wait: 15)
          check!("04c-consignes-vues", screen: "safety")
          finger_tap("J'ai pris connaissance des consignes")
          finger_tap_css("[data-testid=photo-consent]")
          expect(page).to have_button("Prendre la photo", disabled: false)
          check!("04d-photo", screen: "photo")
          finger_tap("Prendre la photo")
          finger_tap_css("[data-testid=photo-confirm]")
          summary!("05-recapitulatif")
          state = with_tenant(acme) { CheckIn.sole.then { |c| [ c.safety_viewed_at.present?, c.photo.attached?, c.visitor.full_name ] } }
          expect(state).to eq([ true, true, "Léa Monteuse" ])
        end

        it "livreur : identité, destinataire, récapitulatif, sans règlement" do
          self.prefix = "#{orientation}-#{scheme}-livreur"
          open_kiosk
          finger_tap("Je n'ai pas de rendez-vous")
          finger_tap("Livreur")
          fill_in "Prénom", with: "Paul"
          fill_in "Nom", with: "Coursier"
          check!("03a-identite", screen: "identity")
          finger_tap("Continuer")
          fill_in "host-query", with: "Fav"
          finger_tap("David Favre")
          summary!("05-recapitulatif")
          expect(with_tenant(acme) { CheckIn.sole.visit.visitor_type.key }).to eq("delivery")
        end
      end
    end
  end
end
