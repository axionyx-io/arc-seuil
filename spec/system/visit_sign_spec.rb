# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Signature à l'avance par lien puis arrivée sans signature (VIS-05, KIO-05)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  it "signe par le lien de l'invitation, puis l'écran du règlement est sauté au kiosque" do
    invited = with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité du site" })
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: Time.current, host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie"))
    end
    token = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: "sign").last }
    visit "/visit/#{token}"
    expect(page).to have_content("Sécurité du site")
    check "J'ai lu le règlement en entier"
    sign_on_pad
    click_button "J'ai lu et j'accepte"
    expect(page).to have_css("[data-testid='signed']")

    activate_kiosk(create(:kiosk, site: site))
    click_button "J'ai un rendez-vous"
    present_qr(with_tenant(acme) { QrToken.arrival(invited, origin: "invitation") })
    confirm_identity!
    expect(page).to have_css("[data-testid='summary']", text: "David Favre")
    expect(with_tenant(acme) { Signature.pluck(:via) }).to eq([ "link" ])
  end

  it "garde la signature tracée quand la fenêtre change de taille (rotation, barre d'adresse)" do
    token = with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité du site" })
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: Time.current)
      vv = create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: "Curie"))
      VisitLink.issue!(visit: visit, visitor: vv.visitor, purpose: "sign").last
    end
    visit "/visit/#{token}"
    check "J'ai lu le règlement en entier"
    sign_on_pad
    expect(page).to have_button("J'ai lu et j'accepte", disabled: false)
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 700, height: 900) }
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 1024, height: 700) }
    expect(page).to have_button("J'ai lu et j'accepte", disabled: false)
    ink = page.evaluate_script(<<~JS)
      (() => { const c = document.querySelector("[data-testid=signature-pad]");
        return Array.from(c.getContext("2d").getImageData(0, 0, c.width, c.height).data).filter((v, i) => i % 4 === 3 && v > 0).length; })()
    JS
    expect(ink).to be > 50
    click_button "J'ai lu et j'accepte"
    expect(page).to have_css("[data-testid='signed']")
  end
end
