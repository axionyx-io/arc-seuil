# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-16 : l'administrateur ajoute une entrée au site (lieu d'attente, copie de l'avis), lui
# rattache un kiosque ; le visiteur qui arrive à ce kiosque est annoncé à l'hôte avec l'entrée, copie à l'entrée (e-mails
# reçus, jobs exécutés).
RSpec.describe "Administration : entrées d'un site (ADM-16)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:kiosk) { create(:kiosk, site: site, name: "Tablette du quai") }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    ActionMailer::Base.deliveries.clear
  end

  def run_queued(class_name)
    SolidQueue::Job.where(class_name: class_name, finished_at: nil).order(:id).each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
  end

  # Écran du site : ajoute l'entrée « livraisons » (lieu d'attente, copie de l'avis) et l'enregistre.
  def add_dock_entrance!
    visit "/app#/admin/sites/#{site.public_id}"
    within("[data-testid='entrances']") do
      click_button "Ajouter une entrée"
      fill_in_advanced "Identifiant interne de l'entrée", with: "livraisons", nth: :last
      find("[name='entrance_1[fr]']").fill_in(with: "Quai des livraisons")
      type_rich("entrance_waiting_1", "Guérite du quai") # éditeur riche (V2 point 15)
      fill_in "entrance-emails-1", with: "quai@acme.example"
    end
    expect(find_field("entrance-emails-1").value).to eq("quai@acme.example")
    click_button "Enregistrer"
    expect(page).to have_css(".flash--notice")
    # Réponse du serveur relue par l'écran : les deux entrées existent, leur clé est figée.
    within("[data-testid='entrances']") { expect(page).to have_field("Identifiant interne de l'entrée", readonly: true, count: 2, visible: :all) }
  end

  # Accueil (liste des kiosques, settings.manage) : rattache la tablette du quai à l'entrée « livraisons ».
  def attach_kiosk_to_dock!
    within("nav.sidebar") { click_link "Accueil" }
    within("tr[data-kiosk='Tablette du quai']") do # liste nommée par aria-label « Entrée »
      find("select[name='kiosk_entrance'][aria-label='Entrée']").select("Quai des livraisons")
      expect(page).to have_css("select[name='kiosk_entrance'] option:checked", text: "Quai des livraisons")
    end
  end

  it "ajoute une entrée, y rattache un kiosque, puis l'avis d'arrivée cite l'entrée et part en copie à l'entrée" do
    sign_in_through_ui("b.keller")
    add_dock_entrance!
    expect(site.reload.entrance_list.map { |e| e["key"] }).to eq(%w[principale livraisons])
    # Point 18 de la V2 (lot 3, gel paresseux du 07/12) : ce qui est enregistré à l'écran n'atteint la tablette qu'à « Publier ».
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }
    attach_kiosk_to_dock!
    # Le choix part en PATCH sans message à l'écran : la base est relue jusqu'à 5 s (rouge 1 fois sur 4 avant, 28/11).
    page.document.synchronize(5) { raise Capybara::ExpectationNotMet unless kiosk.reload.entrance_key == "livraisons" }
    expect(kiosk.reload.entrance_key).to eq("livraisons")

    check_in = with_tenant(acme) do
      visit_record = create(:visit, site: site, host_user: User.find_by!(login: "b.keller"))
      create(:check_in, visit: visit_record, site: site, kiosk: kiosk.reload, visitor: create(:visitor, first_name: "Marie", last_name: "Curie"))
    end
    with_tenant(acme) { ArrivalRecorder.after_arrival!(check_in) }
    run_queued("NotificationDeliveryJob")
    mails = ActionMailer::Base.deliveries
    expect(mails.flat_map(&:to)).to include("quai@acme.example", User.find_by!(login: "b.keller").email)
    expect(mails.map { |m| m.text_part.decoded }).to all(include("Entrée\u00A0: Quai des livraisons", "Guérite du quai"))
  end
end
