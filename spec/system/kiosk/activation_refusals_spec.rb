# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11, KIO-01, KIO-15. (ordre d'Axionyx du 28/11, lot C) :
# « code d'activation refusé sans message », jamais reproduit avec un code simplement faux. Chaque branche de refus est
# rejouée de l'écran à la réponse : code faux, code expiré, code déjà utilisé, trop d'essais (Rack::Attack, 10 par
# minute et par adresse), page restée ouverte dont la session a expiré (jeton CSRF refusé). Chacune doit dire à l'écran,
# dans la page d'activation, pourquoi le code est refusé, et le dire encore 8 s plus tard (aucun retrait automatique).
RSpec.describe "Kiosque : chaque refus du code d'activation dit pourquoi, à l'écran", type: :system do
  let!(:kiosk) { create(:kiosk, site: create(:site, tenants: [ create(:tenant, :acme) ])) }

  def submit(code)
    fill_in "code", with: code
    click_button "Activer"
  end

  def expect_refusal(text)
    expect(page).to have_css("[data-testid='activation-card']")
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    name = RSpec.current_example.description.parameterize.first(40)
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/activation-#{name}.png").to_s, scale: "css") }
    expect(page).to have_css("[role='alert']", text: text, visible: :visible)
    sleep 8.5 # le message de la borne (« Tablette activée ») se retire à 8 s : un refus, jamais
    expect(page).to have_css("[role='alert']", text: text, visible: :visible)
  end

  it "code faux" do
    visit "/kiosk/activate"
    submit("ZZZZ-ZZZZ")
    expect_refusal("Code invalide ou expiré.")
  end

  it "code expiré (plus de 15 minutes)" do
    code = kiosk.issue_activation_code!
    visit "/kiosk/activate"
    travel 16.minutes do
      submit(code)
      expect(page).to have_css("[role='alert']", text: "Code invalide ou expiré.", visible: :visible)
    end
  end

  it "code déjà utilisé par une autre tablette" do
    code = kiosk.issue_activation_code!
    Capybara.using_session(:autre_tablette) do
      visit "/kiosk/activate"
      submit(code)
      expect(page).to have_css("[data-testid='kiosk-screen']")
    end
    visit "/kiosk/activate"
    submit(code)
    expect_refusal("Code invalide ou expiré.")
  end

  it "trop d'essais : la page d'activation le dit, jamais une réponse brute", :frozen_clock do
    visit "/kiosk/activate"
    10.times { submit("ZZZZ-ZZZZ") }
    submit("ZZZZ-ZZZZ")
    expect(page).to have_no_content("too_many_requests")
    expect_refusal("Trop d'essais. Attendez une minute, puis saisissez à nouveau le code.")
  end

  it "page restée ouverte, session expirée (jeton CSRF refusé) : la page le dit et accepte le code à nouveau" do
    ActionController::Base.allow_forgery_protection = true
    code = kiosk.issue_activation_code!
    visit "/kiosk/activate"
    page.driver.with_playwright_page { |pw| pw.context.clear_cookies }
    submit(code)
    expect_refusal("La page avait expiré. Saisissez à nouveau le code.")
    submit(code)
    expect(page).to have_css("[data-testid='kiosk-screen']")
  ensure
    ActionController::Base.allow_forgery_protection = false
  end
end
