# frozen_string_literal: true

# Gestes du visiteur au kiosque pour les specs système : QR présenté, texte du règlement lu jusqu'en bas,
# signature tracée au doigt (souris Playwright sur le canevas).
module KioskHelpers
  def activate_kiosk(kiosk)
    code = kiosk.issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"
  end

  # Attend que le service worker du kiosque soit actif (10 s au plus) ; jamais d'attente infinie dans la page.
  def service_worker_ready?
    page.driver.with_playwright_page do |playwright|
      playwright.evaluate(<<~JS)
        () => Promise.race([
          navigator.serviceWorker.ready.then(() => true),
          new Promise((resolve) => setTimeout(() => resolve(false), 10000)),
        ])
      JS
    end
  end

  def present_qr(token)
    page.execute_script("window.dispatchEvent(new CustomEvent('seuil:qr', { detail: arguments[0] }))", token)
  end

  # Identification par e-mail exact (V2-2, V2-3) : adresse tapée dans le champ de l'écran, puis le bouton qui valide.
  # field : appointment-email (rendez-vous), departure-email (départ), returning-email (déjà venu·e).
  def identify_by_email(email, field: "appointment-email", submit: "Valider")
    fill_in field, with: email
    click_button submit
  end

  # Salutation montrée après une identification (QR ou e-mail, V2-4) : le visiteur confirme que c'est bien lui (« Ce n'est
  # pas moi » revient à l'accueil). Rend le texte de la confirmation.
  ITS_ME = { "fr" => "C'est bien moi", "de" => "Ja, das bin ich", "en" => "Yes, that's me" }.freeze

  def confirm_identity!(locale = "fr")
    text = find("[data-testid='identity-confirm']").text
    click_button ITS_ME.fetch(locale.to_s)
    text
  end

  def read_policy_to_end
    expect(page).to have_css("[data-testid='policy-text']")
    page.execute_script("const el = document.querySelector('[data-testid=policy-text]'); el.scrollTop = el.scrollHeight;")
  end

  def sign_on_pad
    page.driver.with_playwright_page do |playwright|
      box = playwright.locator("[data-testid=signature-pad]").bounding_box
      x, y = box["x"] + 30, box["y"] + (box["height"] / 2)
      playwright.mouse.move(x, y)
      playwright.mouse.down
      6.times { |i| playwright.mouse.move(x + (40 * (i + 1)), y + (i.even? ? -25 : 25), steps: 4) }
      playwright.mouse.up
    end
  end
end

RSpec.configure { |config| config.include KioskHelpers, type: :system }
