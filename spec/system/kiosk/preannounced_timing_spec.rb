# frozen_string_literal: true

require "rails_helper"

# Plan du lot 1 §1.3 (CDC §7.5, §11.1) : un visiteur pré-annoncé s'enregistre en moins de 60 s et en 4 écrans au
# plus (5 sur un accueil partagé, avec le choix de l'entité), en émulation iPad, dans les trois langues. Le QR est
# injecté comme le ferait la caméra ; des délais de lecture et de saisie humains sont simulés. Les durées sont
# versées à tmp/recette/preannounced_timing.json.
RSpec.describe "Kiosque : pré-annoncé en moins de 60 s (KIO-03, §1.3)", :roles, type: :system do
  let(:human_delay) { 1.5 } # secondes de lecture ou de geste par écran
  let(:limit) { 60 }

  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:invited) do
    with_tenant(acme) do
      VisitorType.install_defaults!
      visit = create(:visit, site: site, scheduled_at: Time.current, host_user: create(:user, name: "David Favre"),
                             visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie"))
    end
  end
  # Règlement de sécurité actif ; « signature valable » : le visiteur l'a déjà signé dans sa version courante.
  let!(:safety) { with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "Casque **obligatoire**." }) } }

  before do
    map_groups!(acme)
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 1024, height: 768) }
  end


  def sign_beforehand!
    with_tenant(acme) { create(:signature, visitor: invited.visitor, policy: safety, policy_version: 1, expires_at: 30.days.from_now) }
  end

  def sign_policy(seen, accept)
    read_policy_to_end
    screens_seen(seen)
    sleep human_delay # lecture
    sign_on_pad
    click_button accept
  end

  def record_timing(locale, kind, seen, elapsed)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette"))
    File.open(Rails.root.join("tmp/recette/preannounced_timing.json"), "a") do |file|
      file.puts({ locale: locale, case: kind, screens: seen, seconds: elapsed.round(2), at: Time.current.iso8601 }.to_json)
    end
  end

  def screens_seen(seen)
    current = page.evaluate_script("document.querySelector('[data-testid=kiosk-screen]')?.dataset.screen")
    seen << current if current && seen.last != current
  end

  { "fr" => [ "Français", "J'ai un rendez-vous", "David Favre est prévenu·e", "J'ai lu et j'accepte" ],
    "de" => [ "Deutsch", "Ich habe einen Termin", "David Favre wurde über Ihre Ankunft informiert", "Gelesen und akzeptiert" ],
    "en" => [ "English", "I have an appointment", "David Favre has been told", "I have read and accept" ] }
    .each do |locale, (language, announced, told, accept)|
    { "signature à faire" => true, "signature valable" => false }.each do |kind, must_sign|
      it "enregistre Marie Curie par son QR en #{locale} (#{kind})" do
        sign_beforehand! unless must_sign
        token = with_tenant(acme) { QrToken.arrival(invited, origin: "invitation") }
        activate_kiosk(create(:kiosk, site: site))
        expect(page).to have_css("[data-testid='action-choice']")

        seen = []
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        screens_seen(seen)
        click_button language
        sleep human_delay
        click_button announced
        expect(page).to have_css("[data-testid='qr-scanner']")
        screens_seen(seen)
        sleep human_delay # le visiteur sort son téléphone et présente le QR
        present_qr(token)
        confirm_identity!(locale) # V2-4 : salutation, un toucher de plus sur le même écran
        sign_policy(seen, accept) if must_sign
        expect(page).to have_css("[data-testid='summary']", text: told)
        screens_seen(seen)
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

        expect([ seen.size <= 4, elapsed < limit, with_tenant(acme) { invited.reload.status } ]).to eq([ true, true, "arrived" ])
        record_timing(locale, kind, seen, elapsed)
      end
    end
  end
end
