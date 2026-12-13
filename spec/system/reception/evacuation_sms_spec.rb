# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-07 (SMS d'évacuation aux visiteurs présents) : de l'écran d'urgence au SMS reçu (job de
# remise exécuté comme par la file, passerelle simulée) ; exercice : rien sans le choix explicite, puis aux seuls
# visiteurs qui ont choisi le SMS.
RSpec.describe "Sécurité : SMS d'évacuation aux visiteurs présents (URG-07)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      visit = create(:visit, site: hall)
      visitor = create(:visitor, last_name: "Curie", phone: "079 123 45 67")
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true) # choix SMS : seul destinataire d'un exercice
      create(:check_in, visit: visit, site: hall, visitor: visitor)
    end
    with_tenant(globex) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, last_name: "Planck", phone: "+49 30 1234567")) }
  end

  def hold(selector, ms)
    page.driver.with_playwright_page do |playwright|
      box = playwright.locator(selector).bounding_box
      playwright.mouse.move(box["x"] + 20, box["y"] + 20)
      playwright.mouse.down
      sleep ms / 1000.0
      playwright.mouse.up
    end
  end

  def run_queued(class_name)
    SolidQueue::Job.where(class_name: class_name, finished_at: nil).order(:id).each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
  end

  it "lance une alarme réelle, envoie le SMS d'évacuation par un appui maintenu, puis le dit envoyé" do
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Urgence" }
    uncheck "Exercice (pas une alarme réelle)"
    hold("[data-testid='trigger'] [data-testid='hold-button']", 1800)
    expect(page).to have_css("[data-testid='banner-real']")
    hold("[data-testid='evacuation-sms'] [data-testid='hold-button']", 1800)
    expect(page).to have_css("[data-testid='sms-result']", text: "Destinataires de cet envoi : 2")
    expect(page).to have_css("[data-testid='sms-progress']", text: "0 sur 2")
    run_queued("EvacuationSmsJob")
    expect(page).to have_css("[data-testid='sms-sent']", text: "destinataires : 2") # relu en 5 s au plus
    sent = Seuil::Adapters::Sms::Fake.deliveries
    expect(sent.map { |m| m[:to] }).to contain_exactly("+41791234567", "+49301234567")
    expect(sent.map { |m| m[:body] }).to all(start_with("ÉVACUATION en cours : Hall commun"))
  end

  it "pendant un exercice, ne propose l'envoi qu'après le choix explicite" do
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Urgence" }
    hold("[data-testid='trigger'] [data-testid='hold-button']", 1800)
    expect(page).to have_css("[data-testid='banner-drill']")
    within("[data-testid='evacuation-sms']") { expect(page).to have_no_css("[data-testid='hold-button']") }
    check "Envoyer aussi pendant cet exercice (les visiteurs recevront un vrai SMS)"
    hold("[data-testid='evacuation-sms'] [data-testid='hold-button']", 1800)
    expect(page).to have_css("[data-testid='sms-result']", text: "Destinataires de cet envoi : 1")
    run_queued("EvacuationSmsJob")
    expect(page).to have_css("[data-testid='sms-sent']", text: "destinataires : 1")
    expect(Seuil::Adapters::Sms::Fake.deliveries.map { |m| m[:to] }).to eq([ "+41791234567" ])
  end

  # G5 Axionyx du 14/11 09h26 : passerelle SMS non reliée → bouton absent, message et canal qui marche à la place.
  it "sans passerelle SMS reliée, ne propose pas l'envoi et renvoie à l'appel de vive voix et à la liste imprimable" do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("none")
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Urgence" }
    uncheck "Exercice (pas une alarme réelle)"
    hold("[data-testid='trigger'] [data-testid='hold-button']", 1800)
    expect(page).to have_css("[data-testid='banner-real']")
    within("[data-testid='evacuation-sms']") do
      expect(page).to have_css("[data-testid='sms-unavailable']", text: "SMS non disponible")
      expect(page).to have_no_css("[data-testid='hold-button']")
    end
    expect(page).to have_css("a[data-action='pdf']", text: "Imprimer la liste (PDF)")
    expect(ActsAsTenant.without_tenant { EvacuationSms.count }).to eq(0)
  end
end
