# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : récapitulatif et prévenance de l'hôte (KIO-06, NOT-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    site.site_tenant_for(acme).update_settings!(texts: { "instructions" => { "fr" => "Badge visible en tout temps" },
                                                         "farewell" => { "fr" => "À bientôt chez Acme" } })
  end

  # En aperçu, le seul type prévisualisé est choisi d'office.
  def arrive_without_appointment(choose_type: true)
    click_button "Je n'ai pas de rendez-vous"
    click_button "Livreur" if choose_type
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    click_button "David Favre"
  end

  # V2-5 : plus de retour seul après 15 s ; « Terminer » (ou 5 min sans geste, kiosk_inactivity_spec) revient.
  it "affiche consignes, QR de sortie et texte de fin, prévient l'hôte, reste affiché, puis « Terminer » revient à l'accueil" do
    activate_kiosk(create(:kiosk, site: site))
    arrive_without_appointment
    within("[data-testid='summary']") do
      expect(page).to have_content("David Favre est prévenu·e").and have_content("Badge visible en tout temps")
      expect(page).to have_content("À bientôt chez Acme").and have_css("img[data-testid='departure-qr']")
    end
    expect(with_tenant(acme) { Notification.sole }).to have_attributes(template: "host_mailer.visitor_arrived", status: "queued")
    sleep 16 # au-delà de l'ancien retour à 15 s : le récapitulatif reste
    expect(page).to have_css("[data-testid='summary']")
    click_button "Terminer"
    expect(page).to have_css("[data-testid='action-choice']")
    expect(page).to have_no_css("[data-testid='summary']")
  end

  it "parcourt tout le parcours en aperçu sans rien écrire (ADM-08)" do
    token = KioskPreview.issue(tenant: acme, site: site, visitor_type: with_tenant(acme) { VisitorType.find_by!(key: "delivery") }).first
    visit "/kiosk/preview/#{token}"
    arrive_without_appointment(choose_type: false)
    expect(page).to have_css("[data-testid='summary']", text: "David Favre")
    counts = with_tenant(acme) { [ Visitor, Visit, CheckIn, Signature, Notification ].map(&:count) }
    expect([ counts, SolidQueue::Job.count, User.where(login: "d.favre").count ]).to eq([ [ 0, 0, 0, 0, 0 ], 0, 0 ])
  end
end
