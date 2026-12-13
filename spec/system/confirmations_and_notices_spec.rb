# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-04, INT-08, VIS-01, SEC-02, ADM-13 (audit neutre du 26/11, ergonomie) : « Parti » et
# « Retirer » un webhook agissaient sans confirmation (retirer efface l'historique) ; aucun message après « Enregistrer
# la visite », après « Confirmer » ou « Lever » une alerte, et celui d'un modèle d'e-mail restait hors de l'écran.
RSpec.describe "Confirmations avant d'agir et messages après l'action", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ])
  end

  def arrived!(last_name)
    with_tenant(acme) do
      type = VisitorType.install_defaults!.last
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: Time.current)
      participation = create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: last_name))
      ArrivalRecorder.announced!(participation, site: site, origin: "desk")
    end
  end

  def left?(check_in) = with_tenant(acme) { check_in.reload.left_at.present? }

  it "demande confirmation avant « Parti », au registre et dans la vue des présents" do
    registry_check_in = arrived!("Registre")
    presence_check_in = arrived!("Presence")
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" }
    row = find("[data-testid='registry-rows'] tr", text: "Marie Registre")
    dismiss_confirm(/Marie Registre/) { row.click_button("Enregistrer le départ") }
    expect(left?(registry_check_in)).to be(false)
    accept_confirm(/Marie Registre/) { row.click_button("Enregistrer le départ") }
    expect(page).to have_css("[role='status']", text: "Départ enregistré : Marie Registre")
    expect(left?(registry_check_in)).to be(true)

    within("nav.sidebar") { click_link "Sur site" }
    line = find("tr", text: "Marie Presence")
    dismiss_confirm(/Marie Presence/) { line.click_button("Enregistrer le départ") }
    expect(left?(presence_check_in)).to be(false)
    accept_confirm(/Marie Presence/) { line.click_button("Enregistrer le départ") }
    expect(page).to have_css("[role='status']", text: "Départ enregistré : Marie Presence")
    expect(left?(presence_check_in)).to be(true)
  end

  it "demande confirmation avant de retirer un webhook (son historique disparaît)" do
    with_tenant(acme) { WebhookEndpoint.create!(url: "https://hooks.acme.example/seuil", events: [ "visit.created" ], secret: SecureRandom.hex(32)) }
    sign_in_through_ui("b.keller")
    click_link "Webhooks"
    dismiss_confirm(/historique/) { click_button "Retirer" }
    expect(with_tenant(acme) { WebhookEndpoint.count }).to eq(1)
    accept_confirm(/historique/) { click_button "Retirer" }
    expect(page).to have_css("[role='status']", text: "Webhook retiré")
    expect(with_tenant(acme) { WebhookEndpoint.count }).to eq(0)
  end

  it "confirme l'enregistrement d'une visite sur la liste des visites" do
    with_tenant(acme) { VisitorType.install_defaults! }
    sign_in_through_ui("d.favre")
    click_link "Visites"
    click_link "Nouvelle visite"
    fill_in "Date", with: 3.days.from_now.to_date.iso8601
    within("[data-testid='visitors']") { find("input[aria-label='Nom']").fill_in(with: "Curie") }
    click_button "Enregistrer la visite"
    expect(page).to have_css("[role='status']", text: "Visite enregistrée")
  end

  it "confirme qu'une alerte de la liste de surveillance est levée ou confirmée" do
    with_tenant(acme) do
      entry = create(:watchlist_entry, first_name: "Ivan", last_name: "Interdit", kind: "banned")
      2.times do
        visitor = create(:visitor, first_name: "Ivan", last_name: "Interdit")
        check_in = create(:check_in, visit: create(:visit, site: site), site: site, visitor: visitor)
        create(:watchlist_alert, check_in: check_in, visit: check_in.visit, visitor: visitor, watchlist_entry: entry)
      end
    end
    sign_in_through_ui("c.rossi")
    click_link "Liste de surveillance"
    find("[data-alert-state='open'] [data-action='clear']", match: :first).click
    expect(page).to have_css("[data-testid='watchlist-alerts'] [role='status']", text: "Alerte levée")
    expect(page).to have_css("[data-alert-state='open']", count: 1)
    find("[data-alert-state='open'] [data-action='confirm']").click
    expect(page).to have_css("[data-testid='watchlist-alerts'] [role='status']", text: "Alerte confirmée")
  end

  it "montre le message d'un modèle d'e-mail enregistré à l'écran, près du bouton" do
    page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 1024, height: 600) }
    sign_in_through_ui("b.keller")
    visit "/app#/admin/email_templates"
    accept_confirm("Enregistrer cet e-mail ? Il sera utilisé pour les prochains envois.") { click_button "Enregistrer" } # V2 point 15 : confirmé
    notice = find("[data-testid='email-templates'] [role='status']", text: "Enregistré : utilisé pour les prochains envois.")
    rect = page.evaluate_script("[arguments[0].getBoundingClientRect().top, arguments[0].getBoundingClientRect().bottom, window.innerHeight]", notice)
    expect(rect[0]).to be >= 0
    expect(rect[1]).to be <= rect[2]
  end
end
